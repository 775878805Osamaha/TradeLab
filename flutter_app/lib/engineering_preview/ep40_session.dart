import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'preview_ctrader_foreground.dart';
import 'ep40_market.dart';

const _host = 'tradelab-ctrader-preview-ro.vercel.app';
const _auth = '/auth/ctrader/ep40';
const _read = '/v1/owner-read';
const _device = MethodChannel('tradelab.ep40.device');
const _links = MethodChannel('tradelab.preview.ctraderLink');
String _encode(List<int> b) => base64Url.encode(b).replaceAll('=', '');
String _opaque(Object? v) {
  if (v is! String || !RegExp(r'^[\w-]{43}$').hasMatch(v) ||
      _encode(base64Url.decode('$v=')) != v) {
    throw const FormatException('Unavailable');
  }
  return v;
}
void _check(bool ok) {
  if (!ok) throw const FormatException('Unavailable');
}

enum Ep40Phase { idle, disconnected, incomplete, busy, browser, online, offline, recovery, revocationPending }

/// An immutable slice tied to one owner grant. The cursor is a UTC upper
/// bound, never a stored credential. Only the session can construct it.
final class Ep40History {
  const Ep40History._(this._owner, this._stamp, this._symbol, this._period,
      this._first, this._next, this.rows, this.gaps);
  final Object _owner;
  final int _stamp, _symbol, _first, gaps;
  final String _period;
  final int? _next;
  final List<Ep40Candle> rows;
  bool get canLoadEarlier => _next != null && rows.length < 512;

  bool _matches(Object owner, int stamp, int symbol, String period) =>
      identical(_owner, owner) && _stamp == stamp &&
      _symbol == symbol && _period == period;

  /// The new page is authoritative. Retain only a leading slice outside
  /// its covered range when the entire overlapping suffix agrees exactly.
  Ep40History _withPrefix(Ep40History previous, int width) {
    if (!_matches(previous._owner, previous._stamp, previous._symbol, previous._period) ||
        _next == null || previous._first > _first ||
        previous.rows.last.timestamp > rows.last.timestamp) {
      return this;
    }
    final old = previous.rows;
    final overlap = old.indexWhere((c) => c.timestamp == rows.first.timestamp);
    if (overlap <= 0 || old.length - overlap > rows.length) return this;
    for (var i = overlap; i < old.length; i++) {
      final a = old[i], b = rows[i - overlap];
      if (a.timestamp != b.timestamp || a.open != b.open ||
          a.high != b.high || a.low != b.low || a.close != b.close ||
          a.ticks != b.ticks) {
        return this;
      }
    }
    // The window lower bound advances with each rollover. A clipped
    // prefix must never revive a cursor below that new bound.
    final start = old.indexWhere((c) => c.timestamp >= _first);
    if (start < 0 || start >= overlap) return this;
    final combined = [...old.getRange(start, overlap), ...rows];
    if (combined.length > 512 ||
        combined.last.timestamp - combined.first.timestamp > 89 * 86400000) {
      return this;
    }
    final cursor = previous._next;
    final next = start == 0 && cursor != null && cursor >= _first &&
        cursor == combined.first.timestamp - 1 ? cursor : null;
    var missed = 0;
    for (var i = 1; i < combined.length; i++) {
      if (combined[i].timestamp - combined[i - 1].timestamp > width) missed++;
    }
    return Ep40History._(_owner, _stamp, _symbol, _period, _first,
        next, List.unmodifiable(combined), missed);
  }
}

/// Only a rotating reference reaches Android storage. The mobile bearer and
/// verifier stay process-local. Never retry an ambiguous mutation.
class Ep40Session extends ChangeNotifier with WidgetsBindingObserver {
  Ep40Session({http.Client? client, Future<bool> Function(Uri)? launch, DateTime Function()? clock})
      : _client = client ?? http.Client(),
        _launch = launch ?? ((url) => launchUrl(url, mode: LaunchMode.externalApplication)),
        _clock = clock ?? DateTime.now;

  final http.Client _client;
  final Future<bool> Function(Uri) _launch;
  final DateTime Function() _clock;
  Ep40Phase _phase = Ep40Phase.idle;
  Ep40Phase get phase => _phase;
  final Object _historyOwner = Object();
  int _generation = 0;
  int get generation => _generation;
  int? _account;
  int? get account => _account;
  int get _now => _clock().millisecondsSinceEpoch;
  int _until = 0, _refreshAt = 0;
  bool _stored = false;
  bool get canDisconnect => !_closed && _foreground &&
      (_stored || _revoking) && _phase != Ep40Phase.busy;
  String? _token, _handle, _verifier, _keyId;
  bool _closed = false, _foreground = true, _locked = false;
  bool _attached = false, _revoking = false;
  Timer? _timer;
  bool get readable => !_closed && _foreground && _phase == Ep40Phase.online &&
      _now < _until && _token != null && !_revoking;

  void _state(Ep40Phase next) {
    if (_closed) return;
    _phase = next;
    notifyListeners();
  }

  void _retire() {
    _timer?.cancel();
    _token = null;
    _account = null;
    _until = 0;
    _generation++;
  }

  void _after(Duration delay, Future<void> Function() action) {
    _timer?.cancel();
    if (!_closed) {
      _timer = Timer(delay, () {
        if (_foreground && !_closed) unawaited(action());
      });
    }
  }

  Future<void> start() async {
    if (_attached || _closed) return;
    _attached = true;
    WidgetsBinding.instance.addObserver(this);
    await resume();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closed) return;
    final resumed = state == AppLifecycleState.resumed;
    // Retire page cursors and in-flight reads even if no frame is painted
    // between inactive and resumed. Keep an already submitted rotation intact.
    if (_foreground && !resumed) _generation++;
    _foreground = resumed;
    notifyListeners();
    if (!_foreground || _locked || _revoking) return;
    if (_phase == Ep40Phase.browser) {
      unawaited(complete());
    } else if (_phase == Ep40Phase.offline || (_phase == Ep40Phase.online && (!readable || _now >= _refreshAt))) {
      unawaited(resume());
    }
  }

  Future<Map<String,dynamic>> _request(String path, {Map<String,Object?>? data,
    String? bearer, Map<String,String>? query, int limit = 4096}) async {
    final abort = Completer<void>();
    final req = http.AbortableRequest(data == null ? 'GET' : 'POST',
        Uri.https(_host, path, query), abortTrigger: abort.future)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    if (bearer != null) req.headers['Authorization'] = 'Bearer $bearer';
    if (data != null) {
      req.headers['Content-Type'] = 'application/json';
      req.bodyBytes = utf8.encode(jsonEncode(data));
    }
    // Bound the entire body, including a peer that keeps sending tiny chunks.
    // Cancel the underlying transport as well as the caller's wait.
    Never expire() {
      if (!abort.isCompleted) abort.complete();
      throw TimeoutException('Read deadline');
    }
    final res = await _client.send(req)
        .timeout(const Duration(seconds: 12), onTimeout: expire);
    final bytes = await res.stream.fold<BytesBuilder>(BytesBuilder(), (out, chunk) {
      _check(!_closed && out.length + chunk.length <= limit);
      out.add(chunk);
      return out;
    }).timeout(const Duration(seconds: 6), onTimeout: expire);
    if (res.statusCode == 401 || res.statusCode == 403 || res.statusCode == 404) {
      throw const Ep40MarketDenied();
    }
    _check(!_closed && res.statusCode == 200 && !res.isRedirect &&
        res.headers['content-type']?.split(';').first.trim().toLowerCase() == 'application/json');
    return jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String,dynamic>;
  }

  Future<void> _accept(Map<String,dynamic> result, String? previous) async {
    final token = result['sessionToken'] as String;
    final handle = _opaque(result['reference']);
    final until = result['expiresUtcMs'] as int;
    final id = result['accountId'] as int;
    _check(result.length == 7 && result['demo'] == true && result['scope'] == 'accounts' &&
        result['permission'] == 'read_only' && until > _now && until <= _now + 600000 &&
        id > 0 && id <= 9007199254740991 && token.length == 131 &&
        token.split('.').first == _keyId && token.split('.').length == 3 && token.split('.').every((x) => _opaque(x) == x) &&
        handle != previous && !_closed);
    final ok = await _device.invokeMethod<bool>('store', {'expected': previous, 'reference': handle});
    _check(ok == true && until > _now && !_closed);
    _token = token;
    _until = until;
    _account = id;
    _generation++;
    _handle = _verifier = null;
    _stored = true;
    // A quote ticket needs 20s of remaining validity. Renew before entering
    // that window. A short, non-extendible grant must never create a spin loop.
    final remaining = until - _now;
    _refreshAt = remaining >= 60000 ? until - 30000 : until;
    _after(Duration(milliseconds: _refreshAt - _now), resume);
    _state(Ep40Phase.online);
  }

  Future<void> pair() => _operate('pair');
  Future<void> resume() => _operate('resume');
  Future<void> disconnect() => _operate('disconnect');

  Future<void> _operate(String op, [int attempt = 0]) async {
    if (_locked || _closed || !_foreground || (_revoking && op != 'disconnect') ||
        _handle != null || (op == 'pair' && _phase != Ep40Phase.idle)) {
      return;
    }
    _locked = true;
    _revoking = op == 'disconnect';
    _retire();
    _state(Ep40Phase.busy);
    var submitted = false, safeRetry = false;
    try {
      final ref = await _device.invokeMethod<String>('load');
      _stored = ref != null;
      if (ref == null && op != 'disconnect') {
        final installation = await _device.invokeMethod<String>('installation');
        if (installation != 'fresh') {
          _state(switch (installation) {
            'disconnected' => Ep40Phase.disconnected,
            'incomplete' => Ep40Phase.incomplete,
            _ => Ep40Phase.recovery,
          });
          return;
        }
        if (op == 'resume') {
          _state(Ep40Phase.idle);
          return;
        }
      }
      _check((op == 'pair') == (ref == null));
      if (ref != null) {
        _opaque(ref);
        if (op == 'resume' && await _device.invokeMethod<bool>('retiring') != false) {
          _revoking = true;
          _state(Ep40Phase.revocationPending);
          return;
        }
        if (op == 'disconnect') {
          _check(await _device.invokeMethod<bool>('retire',{'expected':ref}) == true);
        }
      }
      _check(await _links.invokeMethod<bool>('verified', _host) == true);
      final random = Random.secure();
      final verifier = _encode(List.generate(32, (_) => random.nextInt(256)));
      final digest = _encode(sha256.convert(ascii.encode(verifier)).bytes);
      final input = <String,Object?>{'operation': op, 'appChallenge': digest, if (ref != null) 'reference': ref};
      safeRetry = op == 'resume';
      final issued = await _request('$_auth/challenge', data: input);
      safeRetry = false;
      _check(issued.length == 1 && _foreground);
      final challenge = _opaque(issued['challenge']);
      final proof = await _device.invokeMapMethod<String,dynamic>('proof',
          {'operation': op,'appChallenge': digest,'challenge': challenge});
      _check(proof != null && _foreground && !_closed);
      _keyId = _opaque(proof!['keyId']);
      submitted = true;
      final result = await _request('$_auth/proof',
          data: {...input, 'challenge': challenge, 'proof': proof});
      if (op == 'disconnect') {
        _check(result.length == 1 && result['disconnected'] == true &&
            await _device.invokeMethod<bool>('clear', {'expected':ref}) == true);
        _stored = _revoking = false;
        _state(Ep40Phase.disconnected);
      } else if (op == 'pair') {
        _check(result.length == 1 && _foreground);
        _handle = _opaque(result['handle']);
        _verifier = verifier;
        _state(Ep40Phase.browser);
        final url = Uri.https(_host,'$_auth/enroll').replace(fragment:'handle=$_handle');
        _check(await _launch(url));
      } else {
        await _accept(result,ref);
      }
    } on Object catch (error) {
      _handle = _verifier = null;
      if (safeRetry && attempt < 3 && error is! Ep40MarketDenied && error is! FormatException) {
        _after(Duration(seconds: 1 << attempt), () => _operate('resume',attempt+1));
      }
      _state(_revoking ? Ep40Phase.revocationPending :
        submitted || error is Ep40MarketDenied || error is PlatformException ?
        Ep40Phase.recovery : Ep40Phase.offline);
    } finally {
      _locked = false;
    }
  }

  Future<void> complete() async {
    if (_closed || _locked || !_foreground || _phase != Ep40Phase.browser || _handle == null) return;
    _locked = true;
    _state(Ep40Phase.busy);
    try {
      final result = await _request('$_auth/exchange',data:{'handle': _handle,'verifier': _verifier});
      if (result.length == 1 && result['status'] == 'pending') {
        _state(Ep40Phase.browser);
      } else {
        await _accept(result,null);
      }
    } on Object {
      _handle = _verifier = null;
      _state(Ep40Phase.recovery);
    } finally {
      _locked = false;
    }
  }

  Future<Map<String,dynamic>> _data(String suffix,{Map<String,Object?>? data,
    Map<String,String>? query, String? ticket, int limit=4096}) async {
    final version = generation;
    if (!readable) throw const Ep40MarketDenied();
    try {
      final result = await _request('$_read/$suffix',data:data,query:query,
          bearer:ticket ?? _token,limit:limit);
      if (!readable || version != generation) throw const Ep40MarketDenied();
      return result;
    } on Ep40MarketDenied {
      if (version == generation && readable && ticket == null) {
        _retire();
        _state(Ep40Phase.recovery);
      }
      rethrow;
    }
  }

  void onAuthorizationLost() {
    if (!readable) return;
    _retire();
    _state(Ep40Phase.recovery);
  }

  Future<Map<String,dynamic>> balance() => _data('balance');

  Future<Map<int,String>> symbols() async {
    final result = await _data('symbols',limit:1048576);
    final rows = result['symbols'] as List;
    _check(result.length == 1 && rows.isNotEmpty && rows.length <= 20000);
    final catalog = <int,String>{};
    final names = <String>{};
    for (final row in rows) {
      final id = row['id'] as int, name = row['name'] as String;
      _check(row is Map && row.length == 2 && id > 0 && id <= 9007199254740991 &&
          name.isNotEmpty && name.length <= 140 && name.trim() == name &&
          !RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(name) &&
          !catalog.containsKey(id) && names.add(name));
      catalog[id] = name;
    }
    return catalog;
  }

  Future<PreviewQuoteCapability> ticket(int symbol) async {
    final r = await _data('ticket',data:{'account':_account,'symbol':symbol});
    final end = r['expiresUtcMs'] as int;
    _check(r.length == 3 && r['symbol'] == symbol && end > _now && end <= _now + 60000);
    return PreviewQuoteCapability(symbol:symbol,ticket:_opaque(r['ticket']),
        expires:DateTime.fromMillisecondsSinceEpoch(end,isUtc:true));
  }

  Future<List<Ep40Candle>> history(int symbol, String period) async =>
      (await historyPage(symbol, period)).rows;

  Future<Ep40History> historyPage(int symbol, String period, {
    Ep40History? earlierThan, Ep40History? refreshOf,
  }) async {
    final stamp = generation;
    final priorPage = earlierThan;
    final supplied = priorPage ?? refreshOf;
    _check(ep40PeriodMinutes.containsKey(period) && symbol > 0 &&
        (priorPage == null || (refreshOf == null && priorPage.canLoadEarlier)) &&
        (supplied == null || supplied._matches(_historyOwner, stamp, symbol, period)));
    final width = ep40PeriodMinutes[period]! * 60000;
    final cap = await ticket(symbol);
    final latestClosed = (_now ~/ width - 1) * width;
    final last = priorPage?._next ?? latestClosed;
    final first = priorPage?._first ?? last - min(89*86400000,511*width);
    _check(stamp == generation && readable && first > 0 && last >= first &&
        (priorPage == null || priorPage.rows.last.timestamp <= latestClosed));
    final r = await _data('history',ticket:cap.ticket,limit:65536,query:{
      'symbol':'$symbol','period':period,'from':'$first','to':'$last'});
    _check(stamp == generation && readable && _now < cap.expires.millisecondsSinceEpoch &&
        r.length==4 && r.containsKey('nextTo') && r['uncertainGaps'] is List);
    final rows = r['candles'] as List;
    final gaps = r['uncertainGaps'] as List;
    _check(rows.isNotEmpty && rows.length <= 128);
    final result = <Ep40Candle>[];
    var index = 0;
    for (final row in rows) {
      final t = row['timestamp'] as int;
      double field(String key) => (row[key] as num).toDouble();
      final o = field('open'), h = field('high'), l = field('low'), c = field('close');
      _check(row is Map && row.length == 6 && t >= first && t <= last && t % width == 0);
      if (result.isNotEmpty) {
        final prior = result.last.timestamp;
        _check(t>prior);
        if(t-prior>width) {
          _check(index < gaps.length);
          final gap = gaps[index++];
          _check(gap is Map && gap.length==2 && gap['after']==prior && gap['before']==t);
        }
      }
      final v = field('volume');
      _check(v.isFinite && v>=0 && v==v.truncateToDouble());
      final candle=Ep40Candle(timestamp:t,open:o,high:h,low:l,close:c,ticks:v.toInt());
      _check(candle.valid);
      result.add(candle);
    }
    final next = r['nextTo'];
    _check(index == gaps.length && (
      (r['status']=='continue' && next is int && next>=first && next<last && next==result.first.timestamp-1) ||
      (r['status']=='range_lower_edge_reached' && next==null)));

    // Never interpolate a closure or erase a discontinuity between pages.
    // Analytics checks the grid again for its own selected window.
    var gapCount = gaps.length;
    if (priorPage != null) {
      final delta = priorPage.rows.first.timestamp - result.last.timestamp;
      _check(delta >= width && result.length + priorPage.rows.length <= 512);
      gapCount += priorPage.gaps + (delta > width ? 1 : 0);
      result.addAll(priorPage.rows);
    }
    final page = Ep40History._(_historyOwner, stamp, symbol, period, first,
        next as int?, List.unmodifiable(result), gapCount);
    return refreshOf == null ? page : page._withPrefix(refreshOf, width);
  }

  @override
  void dispose() {
    _closed = true;
    if (_attached) WidgetsBinding.instance.removeObserver(this);
    _retire();
    _handle = _verifier = null;
    _client.close();
    super.dispose();
  }
}
