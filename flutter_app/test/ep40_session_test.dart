// Synthetic native and HTTP boundaries. No real broker, phone or OAuth.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_account.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_market.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_session.dart';

const _device = MethodChannel('tradelab.ep40.device');
const _links = MethodChannel('tradelab.preview.ctraderLink');
const _host = 'tradelab-ctrader-preview-ro.vercel.app';
const _auth = '/auth/ctrader/ep40';
const _read = '/v1/owner-read';
const _now = 1735689600000;
String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String _sample(int x) => _encode(List<int>.filled(32, x));
http.Response _json(Object body, [int code = 200]) => http.Response(
      jsonEncode(body),
      code,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, int> _candle(int time) => {
  'timestamp': time, 'open': 10, 'high': 12, 'low': 9, 'close': 11, 'volume': 12,
};

http.Response _page(List<int> times, int width, {
  bool terminal = false,
  Map<String, int> correction = const {},
}) => _json({
  'status': terminal ? 'range_lower_edge_reached' : 'continue',
  'nextTo': terminal ? null : times.first - 1,
  'uncertainGaps': [
    for (var i = 1; i < times.length; i++)
      if (times[i] - times[i - 1] > width)
        {'after': times[i - 1], 'before': times[i]},
  ],
  'candles': [
    for (var i = 0; i < times.length; i++)
      {..._candle(times[i]), if (i == 1) ...correction},
  ],
});

class _Harness {
  http.Response Function(Uri)? page;
  int ticketCount = 0;
  String? reference;
  String installation = 'fresh';
  bool verified = true, acceptStore = true, retiring = false;
  bool pending = false, denyRead = false, disconnected = true;
  int failures = 0, issued = 0, clearCalls = 0;
  int now = _now;
  String? lostProof;
  String? digest;
  bool exchangeMatches = false;
  bool hostMatches = true;
  final urls = <Uri>[];
  final auths = <String?>[];
  final paths = <String>[];
  final proofs = <Map<Object?, Object?>>[];
  final stores = <Map<Object?, Object?>>[];
  final launched = <Uri>[];
  final overrides = <String, Object?>{};
  final sessions = <Ep40Session>[];
  Completer<http.Response>? balance;
  Completer<http.Response>? ticketGate;
  Completer<void>? balanceSent;

  String get token => [_sample(1), _sample(2), _sample(3 + issued)].join('.');

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_links, (call) async =>
        verified && call.method == 'verified' && call.arguments == _host);
    messenger.setMockMethodCallHandler(_device, (call) async {
      if (call.method == 'load') return reference;
      if (call.method == 'installation') return installation;
      if (call.method == 'retiring') return retiring;
      final input = Map<Object?, Object?>.from(call.arguments as Map);
      switch (call.method) {
        case 'proof':
          proofs.add(input);
          return {
            'keyId': _sample(1), 'signature': _sample(2), 'chain': ['AQ', 'Ag'],
          };
        case 'store':
          stores.add(input);
          if (retiring || reference != input['expected'] || !acceptStore) return false;
          reference = input['reference'] as String;
          return true;
        case 'retire':
          if (reference == null || reference != input['expected']) return false;
          retiring = true;
          return true;
        case 'clear':
          clearCalls++;
          if (!retiring || reference == null || reference != input['expected']) return false;
          retiring = false;
          installation = 'disconnected';
          reference = null;
          return true;
        default:
          throw MissingPluginException();
      }
    });
  }

  void tearDown() {
    for (final s in sessions) {
      s.dispose();
    }
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_links, null);
    messenger.setMockMethodCallHandler(_device, null);
  }

  Ep40Session open() {
    final session = Ep40Session(
      client: MockClient(_request),
      launch: (url) async {
        launched.add(url);
        return true;
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
    );
    sessions.add(session);
    return session;
  }

  void close(Ep40Session session) {
    sessions.remove(session);
    session.dispose();
  }

  http.Response _grant() {
    issued++;
    return _json({
      'sessionToken': token,
      'reference': _sample(20 + issued),
      'expiresUtcMs': now + 90000,
      'accountId': 7,
      'permission': 'read_only',
      'scope': 'accounts',
      'demo': true,
      ...overrides,
    });
  }

  Future<http.Response> _request(http.Request req) async {
    final url = req.url;
    hostMatches &= url.origin == 'https://$_host' && url.fragment.isEmpty;
    urls.add(url);
    paths.add(url.path);
    auths.add(req.headers['authorization']);
    final body = req.method == 'POST'
        ? jsonDecode(req.body) as Map<String, dynamic>
        : const <String, dynamic>{};
    if (url.path.startsWith(_read) && denyRead) return _json({}, 403);
    switch (url.path) {
      case '$_auth/challenge':
        if (failures > 0) {
          failures--;
          throw http.ClientException('synthetic transport loss');
        }
        digest = body['appChallenge'] as String;
        return _json({'challenge': _sample(10 + proofs.length)});
      case '$_auth/proof':
        if (body['operation'] == lostProof) {
          throw http.ClientException('synthetic lost acknowledgement');
        }
        if (body['operation'] == 'disconnect') {
          return _json({'disconnected': disconnected});
        }
        if (body['operation'] == 'pair') return _json({'handle': _sample(9)});
        return _grant();
      case '$_auth/exchange':
        final verifier = body['verifier'] as String;
        exchangeMatches = body.length == 2 &&
            body['handle'] == _sample(9) &&
            _encode(sha256.convert(ascii.encode(verifier)).bytes) == digest;
        if (pending) return _json({'status': 'pending'});
        return _grant();
      case '$_read/symbols':
        return _json({'symbols': [{'id': 2, 'name': 'SYNTHETIC'}]});
      case '$_read/ticket':
        if (ticketGate != null) return ticketGate!.future;
        return _json({'ticket': _sample(70 + ticketCount++), 'symbol': 2, 'expiresUtcMs': now + 45000});
      case '$_read/history':
        if (page != null) return page!(url);
        final last = int.parse(url.queryParameters['to']!);
        return _json({
          'status': 'range_lower_edge_reached',
          'nextTo': null,
          'uncertainGaps': [],
          'candles': [
            {'timestamp': last, 'open': 10, 'high': 12, 'low': 9, 'close': 11, 'volume': 12},
          ],
        });
      case '$_read/balance':
        balanceSent?.complete();
        if (balance != null) return balance!.future;
        return _json({'balance': '1.23'});
    }
    return _json({}, 404);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Harness h;
  setUp(() {
    h = _Harness()..install();
  });
  tearDown(() => h.tearDown());

  test('pair binds owner browser to the verifier and stores only a reference', () async {
    final s = h.open();
    await s.start();
    expect(s.phase, Ep40Phase.idle);
    expect(h.paths, isEmpty);
    await Future.wait([s.pair(), s.pair()]);
    expect(s.phase, Ep40Phase.browser);
    expect(h.launched.single.origin, 'https://$_host');
    expect(h.launched.single.path, '$_auth/enroll');
    expect(h.launched.single.query, isEmpty);
    expect(h.launched.single.fragment == 'handle=${_sample(9)}', isTrue);
    final proof = h.proofs.single;
    expect(proof.keys.toSet(), {'operation', 'appChallenge', 'challenge'});
    expect(proof['operation'], 'pair');
    expect(proof['appChallenge'] == h.digest, isTrue);
    expect(proof['challenge'] == _sample(10), isTrue);
    expect(h.stores, isEmpty);
    expect(s.readable, isFalse);
    h.pending = true;
    await s.complete();
    expect(h.exchangeMatches, isTrue);
    expect(s.phase, Ep40Phase.browser);
    expect(h.stores, isEmpty);
    h.pending = false;
    await s.complete();
    expect(h.exchangeMatches, isTrue);
    expect(s.readable, isTrue);
    expect(s.account, 7);
    expect(h.stores.single.keys.toSet(), {'expected', 'reference'});
    expect(h.stores.single['expected'], isNull);
    expect(h.stores.single['reference'] == _sample(21), isTrue);
    expect(h.auths.every((value) => value == null), isTrue);
    expect(h.paths, ['$_auth/challenge', '$_auth/proof', '$_auth/exchange', '$_auth/exchange']);
    expect(h.hostMatches, isTrue);
  });

  test('cold resume rotates the reference and separates ticket and bearer', () async {
    h.reference = _sample(20);
    final first = h.open();
    await first.start();
    expect(first.readable, isTrue);
    final previous = h.token;
    h.close(first);
    final second = h.open();
    await second.start();
    expect(second.readable, isTrue);
    expect(h.stores.last['expected'] == _sample(21), isTrue);
    expect(h.reference == _sample(22), isTrue);
    expect(h.proofs.map((m) => m['operation']), ['resume', 'resume']);
    expect(h.launched, isEmpty);
    expect(await second.symbols(), {2: 'SYNTHETIC'});
    expect(h.auths.last == 'Bearer ${h.token}', isTrue);
    expect(h.auths.last == 'Bearer $previous', isFalse);
    final bars = await second.history(2, 'M3');
    expect(bars.single.ticks, 12);
    expect(bars.single.timestamp, h.now - 180000);
    expect(h.auths.last == 'Bearer ${_sample(70)}', isTrue);
    expect(h.urls.last.queryParameters.keys.toSet(), {'symbol', 'period', 'from', 'to'});
    expect(h.hostMatches, isTrue);
    second.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(second.readable, isFalse);
    await expectLater(second.balance(), throwsA(isA<Ep40MarketDenied>()));
    second.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(second.readable, isTrue);
    h.now += 90000;
    expect(second.readable, isFalse);
    await expectLater(second.balance(), throwsA(isA<Ep40MarketDenied>()));
  });

  test('older history uses the exact cursor, a fresh ticket and a frozen range', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    const width = 180000;
    final end = h.now - width;
    final start = end - 511 * width;
    final received = <int>[];
    h.page = (url) {
      final to = int.parse(url.queryParameters['to']!);
      received.add(to);
      final isFirst = to == end;
      final t = isFirst ? end : end - width;
      return _json({
        'status': 'continue', 'nextTo': t - 1, 'uncertainGaps': [],
        'candles': [_candle(t)],
      });
    };
    final a = await s.historyPage(2, 'M3');
    final b = await s.historyPage(2, 'M3', earlierThan: a);
    expect(a.rows.length, 1);
    expect(b.rows.map((c) => c.timestamp), [end - width, end]);
    expect(b.gaps, 0);
    expect(b.canLoadEarlier, isTrue);
    expect(received, [end, end - 1]);
    expect(h.urls.last.queryParameters['from'], start.toString());
    expect(h.paths.where((p) => p == '$_read/ticket'), hasLength(2));
    expect(h.auths.last, 'Bearer ${_sample(71)}');
    expect(() => b.rows.clear(), throwsUnsupportedError);
    h.page = (_) => _json({
      'status': 'range_lower_edge_reached', 'nextTo': null,
      'candles': [_candle(start), _candle(start + 2 * width)],
      'uncertainGaps': [{'after': start, 'before': start + 2 * width}],
    });
    final c = await s.historyPage(2, 'M3', earlierThan: b);
    expect(c.gaps, 2); // One inside the response, one between pages.
    expect(c.canLoadEarlier, isFalse);
    await expectLater(s.historyPage(2, 'M3', earlierThan: c), throwsFormatException);
    expect(h.ticketCount, 3);
  });

  test('a new close keeps only verified history and the original lower cursor', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    const w = 60000;
    final t = h.now - w;
    h.page = (_) => _page([t - 2*w, t - w, t], w);
    final recent = await s.historyPage(2, 'M1');
    h.page = (_) => _page([t - 6*w, t - 4*w], w);
    final prior = await s.historyPage(2, 'M1', earlierThan: recent);
    expect(prior.gaps, 2);
    h.now += w;
    h.page = (_) => _page([t - w, t, t + w], w);
    final next = await s.historyPage(2, 'M1', refreshOf: prior);
    expect(next.rows.map((c) => c.timestamp),
        [t - 6*w, t - 4*w, t - 2*w, t - w, t, t + w]);
    expect(next.gaps, 2);
    expect(next.canLoadEarlier, isTrue);
    expect(prior.rows.last.timestamp, t);
    expect(() => next.rows.clear(), throwsUnsupportedError);
    h.page = (_) => _page([t - 7*w], w, terminal: true);
    final more = await s.historyPage(2, 'M1', earlierThan: next);
    expect(h.urls.last.queryParameters['from'], (t + w - 511*w).toString());
    expect(h.urls.last.queryParameters['to'], (t - 6*w - 1).toString());
    expect(h.ticketCount, 4);
    expect(more.gaps, 2);
    expect(more.rows, hasLength(7));
    expect(more.canLoadEarlier, isFalse);
  });

  test('provider corrections, absent overlaps and changed gaps replace the old prefix', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    const w = 60000;
    final t = h.now - w;
    h.page = (_) => _page([t - 3*w, t - 2*w, t - w, t], w);
    final old = await s.historyPage(2, 'M1');
    h.now += w;
    for (final patch in [
      {'open': 11}, {'high': 13}, {'low': 8}, {'close': 10}, {'volume': 13},
    ]) {
      h.page = (_) => _page([t - w, t, t + w], w, correction: patch);
      final next = await s.historyPage(2, 'M1', refreshOf: old);
      expect(next.rows.first.timestamp, t - w, reason: patch.keys.single);
      expect(next.rows, hasLength(3));
      expect(next.canLoadEarlier, isTrue);
    }
    for (final times in [[t + w], [t - 2*w, t, t + w], [t - w, t + w], [t - w]]) {
      h.page = (_) => _page(times, w);
      final next = await s.historyPage(2, 'M1', refreshOf: old);
      expect(next.rows.map((c) => c.timestamp), times);
    }
    h.page = (_) => _page([t - w, t, t + w], w, terminal: true);
    final terminal = await s.historyPage(2, 'M1', refreshOf: old);
    expect(terminal.rows, hasLength(3));
    expect(terminal.canLoadEarlier, isFalse);
    expect(old.rows, hasLength(4));
  });

  for (final (period, minutes, limit) in [('M1', 1, 512), ('H12', 720, 179)]) {
    test('rollover clips $period to $limit opens and never revives a clipped cursor', () async {
      h.reference = _sample(20);
      h.now -= 1000;
      final session = h.open();
      await session.start();
      final w = minutes * 60000;
      h.page = (url) {
        final from = int.parse(url.queryParameters['from']!);
        final end = int.parse(url.queryParameters['to']!) ~/ w * w;
        final start = end - 127*w < from ? from : end - 127*w;
        return _page([for (int i = start; i <= end; i += w) i], w, terminal: start == from);
      };
      var prior = await session.historyPage(2, period);
      while (prior.canLoadEarlier) {
        prior = await session.historyPage(2, period, earlierThan: prior);
      }
      expect(prior.rows, hasLength(limit));
      h.now += 1000;
      final next = await session.historyPage(2, period, refreshOf: prior);
      expect(next.rows, hasLength(limit));
      expect(next.rows.first.timestamp, prior.rows.first.timestamp + w);
      expect(next.rows.last.timestamp, h.now - w);
      expect(next.rows.last.timestamp - next.rows.first.timestamp, lessThanOrEqualTo(89*86400000));
      expect(next.gaps, 0);
      expect(next.canLoadEarlier, isFalse);
    });
  }

  test('changed grant while a rollover is in flight never publishes a new page', () async {
    h.reference = _sample(20);
    h.overrides['expiresUtcMs'] = h.now + 180000;
    final s = h.open();
    await s.start();
    const w = 60000;
    final t = h.now - w;
    h.page = (_) => _page([t - w, t], w);
    final old = await s.historyPage(2, 'M1');
    h.now += w;
    h.page = (_) {
      s.didChangeAppLifecycleState(AppLifecycleState.inactive);
      s.didChangeAppLifecycleState(AppLifecycleState.resumed);
      return _page([t, t + w], w);
    };
    await expectLater(s.historyPage(2, 'M1', refreshOf: old), throwsA(isA<Ep40MarketDenied>()));
    expect(old.rows.last.timestamp, t);
  });

  test('wrong symbol, interval, session or grant fails before issuing a ticket', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    final t = h.now - 180000;
    h.page = (_) => _json({
      'status': 'continue', 'nextTo': t - 1, 'uncertainGaps': [],
      'candles': [_candle(t)],
    });
    final a = await s.historyPage(2, 'M3');
    await expectLater(s.historyPage(3, 'M3', earlierThan: a), throwsFormatException);
    await expectLater(s.historyPage(2, 'M1', earlierThan: a), throwsFormatException);
    await expectLater(s.historyPage(3, 'M3', refreshOf: a), throwsFormatException);
    await expectLater(s.historyPage(2, 'M1', refreshOf: a), throwsFormatException);
    await expectLater(s.historyPage(2, 'M3', refreshOf: a, earlierThan: a), throwsFormatException);
    final other = h.open();
    await other.start();
    await expectLater(other.historyPage(2, 'M3', earlierThan: a), throwsFormatException);
    await expectLater(other.historyPage(2, 'M3', refreshOf: a), throwsFormatException);
    await s.resume();
    await expectLater(s.historyPage(2, 'M3', earlierThan: a), throwsFormatException);
    await expectLater(s.historyPage(2, 'M3', refreshOf: a), throwsFormatException);
    expect(h.ticketCount, 1);
  });

  test('overlap, off-grid row, undeclared gap and invalid continuation cannot mutate history', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    const width = 180000;
    final t = h.now - width;
    h.page = (_) => _json({
      'status': 'continue', 'nextTo': t - 1, 'uncertainGaps': [],
      'candles': [_candle(t)],
    });
    final a = await s.historyPage(2, 'M3');
    for (final times in [[t], [t - 1], [t - 3*width, t - width], [t - width]]) {
      h.page = (_) => _json({
        'status': 'continue',
        'nextTo': times.first - (times.length == 1 && times.first == t - width ? 2 : 1),
        'uncertainGaps': [], 'candles': times.map(_candle).toList(),
      });
      await expectLater(s.historyPage(2, 'M3', earlierThan: a), throwsFormatException);
      expect(a.rows.single.timestamp, t);
      expect(s.readable, isTrue);
    }
  });

  test('link failure and rejected native CAS prevent a usable session', () async {
    final s = h.open();
    h.verified = false;
    await s.pair();
    expect(h.paths, isEmpty);
    expect(h.launched, isEmpty);
    h.verified = true;
    h.reference = _sample(20);
    h.acceptStore = false;
    await s.resume();
    expect(h.stores, hasLength(1));
    expect(h.reference == _sample(20), isTrue);
    expect(s.phase, Ep40Phase.recovery);
    expect(s.readable, isFalse);
    expect(s.account, isNull);
  });

  test('wrong scope, account type, lifetime or reference are never committed', () async {
    h.reference = _sample(20);
    for (final override in [
      {'scope': 'trading'},
      {'permission': 'trade'},
      {'demo': false},
      {'expiresUtcMs': _now},
      {'expiresUtcMs': _now + 600001},
      {'reference': _sample(20)},
      {'sessionToken': 'invalid'},
      {'sessionToken': [_sample(88), _sample(2), _sample(3)].join('.')},
      {'extra': true},
    ]) {
      h.overrides..clear()..addAll(override);
      final s = h.open();
      await s.start();
      expect(s.phase, Ep40Phase.recovery);
      expect(s.readable, isFalse);
      expect(h.stores, isEmpty);
      h.close(s);
    }
  });

  test('disconnect requires server confirmation and blocks resume until resolved', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    h.lostProof = 'disconnect';
    await s.disconnect();
    expect(s.phase, Ep40Phase.revocationPending);
    expect(s.canDisconnect, isTrue);
    expect(h.clearCalls, 0);
    expect(s.readable, isFalse);
    final attempts = h.proofs.length;
    await s.resume();
    expect(h.proofs, hasLength(attempts));
    expect(h.retiring, isTrue);
    h.close(s);
    final cold = h.open();
    await cold.start();
    expect(cold.phase, Ep40Phase.revocationPending);
    expect(cold.readable, isFalse);
    expect(h.proofs, hasLength(attempts));
    h.lostProof = null;
    h.disconnected = false;
    await cold.disconnect();
    expect(h.clearCalls, 0);
    expect(h.reference, isNotNull);
    h.disconnected = true;
    await cold.disconnect();
    expect(h.clearCalls, 1);
    expect(h.reference, isNull);
    expect(h.retiring, isFalse);
    expect(cold.phase, Ep40Phase.disconnected);
    final afterDisconnect = h.paths.length;
    h.close(cold);
    final reopened = h.open();
    await reopened.start();
    await reopened.pair();
    expect(reopened.phase, Ep40Phase.disconnected);
    expect(h.paths.length, afterDisconnect);
    expect(h.launched, isEmpty);
    expect(cold.account, isNull);
  });

  test('revocation discards pending reads even if the response later succeeds', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    h.balance = Completer<http.Response>();
    h.balanceSent = Completer<void>();
    final result = s.balance();
    await h.balanceSent!.future;
    await s.disconnect();
    h.balance!.complete(_json({'balance': '1.23'}));
    await expectLater(result, throwsA(isA<Ep40MarketDenied>()));
    expect(s.readable, isFalse);
    expect(s.phase, Ep40Phase.disconnected);
  });

  test('fast background round trip retires pending reads and history without rotating a fresh grant', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    final t = h.now - 180000;
    h.page = (_) => _json({
      'status': 'continue', 'nextTo': t - 1, 'uncertainGaps': [],
      'candles': [_candle(t)],
    });
    final previous = await s.historyPage(2, 'M3');
    h.balance = Completer<http.Response>();
    h.balanceSent = Completer<void>();
    final pending = s.balance();
    await h.balanceSent!.future;
    final old = s.generation;
    s.didChangeAppLifecycleState(AppLifecycleState.inactive);
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(s.generation, old + 1);
    final discarded = expectLater(pending, throwsA(isA<Ep40MarketDenied>()));
    h.balance!.complete(_json({'balance': '1.23'}));
    await discarded;
    await expectLater(s.historyPage(2, 'M3', earlierThan: previous), throwsFormatException);
    expect(h.ticketCount, 1);
    expect(s.readable, isTrue);
    expect((await s.historyPage(2, 'M3')).rows.single.timestamp, t);
    expect(h.issued, 1);
  });

  testWidgets('revocation hides an open broker symbol sheet and prohibits late selection', (tester) async {
    h.reference = _sample(20);
    // Both the live panel and closed history stop at this mocked HTTP port.
    // A WebSocket upgrade cannot be attempted without a ticket.
    h.ticketGate = Completer<http.Response>();
    final s = h.open();
    await s.start();
    await tester.pumpWidget(MaterialApp(home: Ep40Account(session: s)));
    await tester.pump();
    await tester.pump();
    expect(find.text('SYNTHETIC'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.widgetWithText(ListTile, 'SYNTHETIC'), findsOneWidget);
    s.onAuthorizationLost();
    await tester.pump();
    expect(find.text('SYNTHETIC'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    final close = find.byKey(const Key('ep40-symbol-picker-retired'));
    expect(close, findsOneWidget);
    h.ticketGate!.complete(_json({}, 403));
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(s.phase, Ep40Phase.recovery);
    expect(h.paths, isNot(contains('$_read/history')));
    expect(h.paths, isNot(contains('$_read/balance')));
    await tester.pumpWidget(const SizedBox.shrink());
    h.close(s);
  });

  test('an orphan signing key or ambiguous native state never starts new enrollment', () async {
    for (final state in ['incomplete', 'disconnected', 'bound', 'unknown']) {
      final s = h.open();
      h.installation = state;
      await s.pair();
      await s.resume();
      expect(s.phase, state == 'incomplete' ? Ep40Phase.incomplete :
          state == 'disconnected' ? Ep40Phase.disconnected : Ep40Phase.recovery);
      expect(s.readable, isFalse);
      expect(h.paths, isEmpty);
      expect(h.launched, isEmpty);
      h.close(s);
    }
  });

  test('a rejected bearer retires the active view and retains the recovery handle', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    h.denyRead = true;
    await expectLater(s.symbols(), throwsA(isA<Ep40MarketDenied>()));
    expect(s.phase, Ep40Phase.recovery);
    expect(s.account, isNull);
    expect(h.reference, isNotNull);
    expect(h.clearCalls, 0);
    expect(s.canDisconnect, isTrue);
    await s.disconnect();
    expect(h.clearCalls, 1);
    expect(s.canDisconnect, isFalse);
  });

  test('return after early renewal threshold rotates only once', () async {
    h.reference = _sample(20);
    final s = h.open();
    await s.start();
    s.didChangeAppLifecycleState(AppLifecycleState.paused);
    h.now += 61000;
    final active = Completer<void>();
    s.addListener(() {
      if (s.readable && h.issued == 2 && !active.isCompleted) active.complete();
    });
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    s.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await active.future.timeout(const Duration(seconds: 2));
    expect(h.stores, hasLength(2));
    expect(h.proofs, hasLength(2));
    expect(h.launched, isEmpty);
  });

  testWidgets('bounded pre-proof backoff never retries a submitted mutation', (tester) async {
    h.reference = _sample(20);
    h.failures = 2;
    final s = h.open();
    await s.start();
    expect(s.phase, Ep40Phase.offline);
    await tester.pump(const Duration(milliseconds: 999));
    expect(h.paths, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(h.paths, hasLength(2));
    h.lostProof = 'resume';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(s.phase, Ep40Phase.recovery);
    expect(h.proofs, hasLength(1));
    await tester.pump(const Duration(seconds: 30));
    expect(h.proofs, hasLength(1));
    expect(h.stores, isEmpty);
    h.close(s);
  });

  testWidgets('account UI waits for an independently approved browser exchange', (tester) async {
    final s = h.open();
    await s.start();
    await tester.pumpWidget(MaterialApp(home: Ep40Account(session: s)));
    await tester.tap(find.text('Verify and connect'));
    await tester.pumpAndSettle();
    expect(find.text('Complete verification'), findsOneWidget);
    expect(h.stores, isEmpty);
    h.overrides['demo'] = false;
    await tester.tap(find.text('Complete verification'));
    await tester.pumpAndSettle();
    expect(find.text('Check saved session'), findsOneWidget);
    expect(find.text('Disconnect this device'), findsNothing);
    expect(h.stores, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    h.close(s);
  });
}
