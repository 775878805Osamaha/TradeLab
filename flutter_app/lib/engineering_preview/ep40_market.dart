// EP40 source only. The foreground grants and closed history come from the
// authenticated owner flow. Neither OAuth tokens nor order entry belong here.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'preview_ctrader_foreground.dart';

const ep40PeriodMinutes = <String, int>{
  'M1': 1,
  'M2': 2,
  'M3': 3,
  'M4': 4,
  'M5': 5,
  'M10': 10,
  'M15': 15,
  'M30': 30,
  'H1': 60,
  'H4': 240,
  'H12': 720,
};

/// A confirmed authorization failure. Never retry until a new owner session.
final class Ep40MarketDenied implements Exception {
  const Ep40MarketDenied();
}

final class Ep40Candle {
  const Ep40Candle({
    required this.timestamp,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    this.ticks,
  });

  /// Start of the UTC bucket in milliseconds.
  final int timestamp;
  final double open, high, low, close;
  // Provider-reported tick count. Unavailable for sampled Bid candles.
  final int? ticks;

  bool get valid =>
      timestamp > 0 &&
      (ticks == null || (ticks! >= 0 && ticks! <= 9007199254740991)) &&
      open.isFinite &&
      high.isFinite &&
      low.isFinite &&
      close.isFinite &&
      low > 0 &&
      low <= math.min(open, close) &&
      high >= math.max(open, close);
}

/// A provisional Bid candle from observed WebSocket samples only. Never
/// promote a sampled bar to a closed broker candle, even across a reconnect.
final class Ep40FormingBid {
  Ep40FormingBid(String period)
      : width = (ep40PeriodMinutes[period] ??
                (throw const FormatException('Unsupported period'))) *
            60000;

  final int width;
  Ep40Candle? _bar;
  Ep40Candle? get bar => _bar;
  int _latest = 0;

  bool add(PreviewBidAsk quote) {
    final price = quote.bid.toDouble();
    if (!price.isFinite ||
        price <= 0 ||
        quote.utcMs < width ||
        quote.utcMs < _latest) {
      return false;
    }
    _latest = quote.utcMs;
    final start = _latest - _latest % width;
    final old = _bar;
    final same = old != null && old.timestamp == start ? old : null;
    _bar = Ep40Candle(
      timestamp: start,
      open: same?.open ?? price,
      high: math.max(price, same?.high ?? price),
      low: math.min(price, same?.low ?? price),
      close: price,
    );
    return true;
  }

  // Keep the timestamp watermark so a delayed frame from a new socket cannot
  // move the display backwards after losing network coverage.
  void interrupt() => _bar = null;
}

final class _Balance {
  _Balance(this.amount, this.asset, this.at);
  static const maxAgeMs = 15000;
  final String amount;
  final int asset, at;
  bool fresh(int now) => at <= now + 1000 && now - at <= maxAgeMs;

  static _Balance? parse(Map<String, dynamic> body, int now) {
    final amount = body['balance'];
    final asset = body['depositAssetId'];
    final at = body['asOfUtcMs'];
    if (body.length != 5 ||
        body['demo'] != true ||
        body['scope'] != 'accounts' ||
        amount is! String ||
        !RegExp(r'^-?(?:0|[1-9][0-9]{0,18})(?:\.[0-9]{1,18})?$')
            .hasMatch(amount) ||
        asset is! int ||
        asset < 1 ||
        asset > 9007199254740991 ||
        at is! int ||
        at <= 0 ||
        at > now + 1000 ||
        now - at > maxAgeMs) {
      return null;
    }
    return _Balance(amount, asset, at);
  }
}

final class _PinnedUpgrade implements HttpClient {
  _PinnedUpgrade(this.client, this.host);
  final HttpClient client;
  final String host;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (method != 'GET' ||
        url.scheme != 'https' ||
        url.host != host ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        url.path != '/v1/owner-read/quotes') {
      throw const Ep40MarketDenied();
    }
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<WebSocket> _dial(PreviewQuoteCapability grant) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    return await WebSocket.connect(
      grant.endpoint.toString(),
      headers: {'Authorization': 'Bearer ${grant.ticket}'},
      customClient: _PinnedUpgrade(http, grant.endpoint.host),
    ).timeout(const Duration(seconds: 6), onTimeout: () {
      http.close(force: true);
      throw TimeoutException('Quote upgrade');
    });
  } finally {
    http.close();
  }
}

/// Mount with a key unique to the verified owner session. A null ticket is an
/// authorization denial. A transport interruption must instead throw.
class Ep40MarketPanel extends StatefulWidget {
  const Ep40MarketPanel({
    super.key,
    required this.symbol,
    required this.symbolName,
    required this.period,
    required this.issueTicket,
    required this.loadBalance,
    this.history = const [],
    this.active = true,
    this.arabic,
    this.dial,
    this.onHistoryNeeded,
    this.onAuthorizationLost,
    this.now,
  });

  final int symbol;
  final String symbolName, period;
  final Future<PreviewQuoteCapability?> Function(int symbol) issueTicket;
  final Future<Map<String, dynamic>> Function() loadBalance;
  final List<Ep40Candle> history;
  final bool active;
  final bool? arabic;
  final PreviewQuoteDial? dial;
  final VoidCallback? onHistoryNeeded;
  /// Retire the containing account and analytics when the socket rejects
  /// the grant. Ordinary network losses retain the bounded retry path.
  final VoidCallback? onAuthorizationLost;
  final DateTime Function()? now;

  @override
  State<Ep40MarketPanel> createState() => _Ep40MarketPanelState();
}

class _Ep40MarketPanelState extends State<Ep40MarketPanel>
    with WidgetsBindingObserver {
  bool _foreground = false, _denied = false, _offline = false;
  int _generation = 0, _attempt = 0;
  int? _previousBucket;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnect, _deadline, _freshness, _balanceDeadline, _balanceRefresh;
  PreviewBidAsk? _quote;
  Ep40FormingBid? _forming;
  _Balance? _balance;
  List<Ep40Candle>? _retiredHistory;

  DateTime _now() => widget.now?.call() ?? DateTime.now();
  bool get _visible => _foreground && widget.active && !_denied;
  bool _current(int id) => mounted && id == _generation && _visible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _reset();
  }

  @override
  void didUpdateWidget(covariant Ep40MarketPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.symbol != oldWidget.symbol ||
        widget.period != oldWidget.period ||
        widget.active != oldWidget.active) {
      if (widget.symbol != oldWidget.symbol || widget.period != oldWidget.period) {
        _retiredHistory = oldWidget.history;
      }
      _reset();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _foreground) return;
    _foreground = resumed;
    setState(_reset);
  }

  static Future<void> _close(WebSocket socket) async {
    try {
      await socket.close();
    } catch (_) {
      // Retired transports must not publish errors or data into a new session.
    }
  }

  void _retire() {
    _generation++;
    _deadline?.cancel();
    _freshness?.cancel();
    _balanceDeadline?.cancel();
    _balanceRefresh?.cancel();
    _reconnect?.cancel();
    final socket = _socket;
    _socket = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    if (socket != null) unawaited(_close(socket));
    _quote = null;
    _balance = null;
    _forming?.interrupt();
  }

  void _reset() {
    _retire();
    _offline = false;
    _attempt = 0;
    _previousBucket = null;
    _forming = ep40PeriodMinutes.containsKey(widget.period)
        ? Ep40FormingBid(widget.period)
        : null;
    if (_visible &&
        widget.symbol > 0 &&
        widget.symbol <= 9007199254740991 &&
        _forming != null) {
      final id = _generation;
      scheduleMicrotask(() => _start(id));
    }
  }

  void _retry(int id, {bool denied = false, bool recycle = false}) {
    if (!_current(id)) return;
    setState(() {
      _retire();
      _denied = denied;
      if (_denied) return;
      if (recycle) _attempt = 0;
      if (_attempt >= 3) {
        _offline = true;
        return;
      }
      final delay = recycle
          ? const Duration(milliseconds: 250)
          : Duration(seconds: 1 << _attempt++);
      final next = _generation;
      _reconnect = Timer(delay, () => _start(next));
    });
    if (denied) widget.onAuthorizationLost?.call();
  }

  // Renewal of the WebSocket ticket can be much slower than balance
  // expiry. Schedule one foreground read after its predecessor settles.
  // The HTTP session already bounds headers plus body to at most 18 s.
  Future<void> _readBalance(int id, DateTime renewAt) async {
    if (!_current(id) || !_now().isBefore(renewAt)) return;
    var delay = const Duration(seconds: 10);
    try {
      final value = await widget.loadBalance().timeout(const Duration(seconds: 19));
      if (!_current(id)) return;
      final now = _now().millisecondsSinceEpoch;
      final prior = _balance;
      final row = _Balance.parse(value, now);
      if (prior != null && row != null &&
          (row.asset != prior.asset || row.at < prior.at ||
           (row.at == prior.at && row.amount != prior.amount))) {
        // Never overwrite a newer observation or silently change the
        // account denomination. Keep the previous, independent expiry.
        return;
      }
      setState(() => _balance = row);
      _balanceDeadline?.cancel();
      if (row != null) {
        final next = (row.at + 10000 - now).clamp(5000, 10000).toInt();
        delay = Duration(milliseconds: next);
        _balanceDeadline = Timer(
          Duration(milliseconds: row.at + _Balance.maxAgeMs + 1 - now),
          () {
            if (_current(id) && identical(row, _balance)) {
              setState(() => _balance = null);
            }
          },
        );
      }
    } on Ep40MarketDenied {
      _retry(id, denied: true);
    } catch (_) {
      if (_current(id)) setState(() => _balance = null);
    } finally {
      if (_current(id) &&
          _now().add(delay + const Duration(seconds: 2)).isBefore(renewAt)) {
        _balanceRefresh = Timer(delay, () {
          unawaited(_readBalance(id, renewAt));
        });
      }
    }
  }

  Future<void> _start(int id) async {
    if (!_current(id)) return;
    try {
      final grant = await widget
          .issueTicket(widget.symbol)
          .timeout(const Duration(seconds: 8));
      if (!_current(id)) return;
      if (grant == null || grant.symbol != widget.symbol) {
        throw const Ep40MarketDenied();
      }
      final start = _now();
      final renewal = previewQuoteRenewalDelay(grant.expires, start);
      if (renewal == null ||
          grant.expires.difference(start) > const Duration(seconds: 61)) {
        throw const Ep40MarketDenied();
      }
      _deadline = Timer(renewal, () {
        _retry(id, recycle: _socket != null);
      });
      unawaited(_readBalance(id, start.add(renewal)));
      final socket = await (widget.dial ?? _dial)(grant);
      if (!_current(id) || !_now().isBefore(grant.expires)) {
        unawaited(_close(socket));
        _retry(id);
        return;
      }
      _socket = socket;
      final opened = _now();
      _subscription = socket.listen(
        (Object? frame) {
          if (!_current(id)) return;
          final time = _now();
          if (!time.isBefore(grant.expires)) {
            _retry(id);
            return;
          }
          final ms = time.millisecondsSinceEpoch;
          final tick = PreviewBidAsk.decode(frame, grant.symbol, ms);
          final width = _forming!.width;
          // Clock tolerance on the transport must never advance the candle
          // or trigger a history request before this UTC bucket has begun.
          if (tick == null ||
              tick.utcMs ~/ width > ms ~/ width ||
              !_forming!.add(tick)) return;
          final bucket = _forming!.bar!.timestamp;
          final history = widget.history;
          final changed = _previousBucket != null
              ? _previousBucket != bucket
              : !identical(history, _retiredHistory) &&
                  history.isNotEmpty &&
                  history.last.valid &&
                  bucket - history.last.timestamp > width;
          _previousBucket = bucket;
          setState(() => _quote = tick);
          _freshness?.cancel();
          _freshness = Timer(
            Duration(milliseconds: math.min(3000, tick.utcMs + 5000 - ms)),
            () {
              if (_current(id)) setState(() => _quote = null);
            },
          );
          if (changed) widget.onHistoryNeeded?.call();
        },
        onDone: () {
          final planned = socket.closeCode == 1012 &&
              _now().difference(opened) >= const Duration(seconds: 20);
          _retry(id, denied: socket.closeCode == 1008, recycle: planned);
        },
        onError: (Object _) => _retry(id),
        cancelOnError: true,
      );
    } on Ep40MarketDenied {
      _retry(id, denied: true);
    } catch (_) {
      _retry(id);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retire();
    super.dispose();
  }

  List<Ep40Candle> _closed(int now) {
    final rows = widget.history;
    if (identical(rows, _retiredHistory) || rows.isEmpty) return const [];
    final width = _forming!.width;
    final limit = now - now % width;
    final start = math.max(0, rows.length - 60);
    var last = 0;
    for (var i = start; i < rows.length; i++) {
      final row = rows[i];
      if (!row.valid ||
          row.timestamp % width != 0 ||
          row.timestamp <= last ||
          row.timestamp >= limit) {
        return const [];
      }
      last = row.timestamp;
    }
    return rows.sublist(start);
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.arabic ?? Directionality.of(context) == TextDirection.rtl;
    String tr(String en, String arabic) => ar ? arabic : en;
    if (!_visible || _forming == null || widget.symbol < 1 ||
        widget.symbol > 9007199254740991) {
      return Text(_denied
          ? tr('Owner verification required', 'يلزم التحقق من المالك')
          : tr('Market data unavailable', 'بيانات السوق غير متاحة'));
    }
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final quote = _quote;
    final ms = _now().millisecondsSinceEpoch;
    final balance = _balance?.fresh(ms) == true ? _balance : null;
    final history = _closed(ms);
    final last = _forming!.bar;
    final forming = quote != null &&
            last != null &&
            last.timestamp <= ms &&
            last.timestamp + _forming!.width > ms &&
            (history.isEmpty || last.timestamp > history.last.timestamp)
        ? last
        : null;
    final state = _offline
        ? tr('Offline', 'غير متصل')
        : quote == null
            ? tr('Waiting for price', 'بانتظار السعر')
            : tr('Receiving quotes', 'تصل الأسعار');
    Widget metric(String label, String value, Color tint) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: text.labelMedium),
            Text(
              value,
              textDirection: TextDirection.ltr,
              style: text.titleMedium?.copyWith(
                color: tint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );

    return Directionality(
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${widget.symbolName} · ${widget.period}',
                    textDirection: TextDirection.ltr,
                    style: text.titleLarge,
                  ),
                  Text(tr('Demo · Read only', 'تجريبي · قراءة فقط'),
                      style: text.labelLarge),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 24,
                runSpacing: 10,
                children: [
                  metric(tr('Bid', 'سعر البيع'), quote?.bid.toString() ?? '—',
                      colors.primary),
                  metric(tr('Ask', 'سعر الشراء'), quote?.ask.toString() ?? '—',
                      colors.tertiary),
                  metric(tr('Balance', 'الرصيد'), balance?.amount ?? '—',
                      colors.onSurface),
                ],
              ),
              if (balance != null)
                Text(
                  '${tr('Deposit asset', 'أصل الإيداع')} #${balance.asset} · '
                  '${_utc(balance.at)} UTC',
                  style: text.bodySmall,
                ),
              const SizedBox(height: 12),
              if (history.isNotEmpty || forming != null)
                Semantics(
                  label: tr('Closed candles and provisional Bid',
                      'الشموع المغلقة وسعر البيع المبدئي'),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('ep40-market-chart'),
                      size: const Size(double.infinity, 136),
                      painter: _Candles(
                        history, forming, _forming!.width, colors,
                      ),
                    ),
                  ),
                ),
              if (forming != null) ...[
                Text(
                  tr('Partial Bid candle · observed quotes only',
                      'شمعة بيع جزئية من الأسعار المستلمة فقط'),
                  style: text.bodySmall,
                ),
                Text(
                  '${_utc(forming.timestamp)} UTC  O ${forming.open}  '
                  'H ${forming.high}  L ${forming.low}  C ${forming.close}',
                  key: const ValueKey('ep40-forming'),
                  textDirection: TextDirection.ltr,
                  style: text.labelMedium,
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(state, style: text.bodySmall),
                  if (quote?.gapUnverified == true)
                    Text(tr('Gap unverified', 'فجوة غير مؤكدة'),
                        style: text.bodySmall),
                  if (_offline)
                    OutlinedButton.icon(
                      onPressed: () => setState(_reset),
                      icon: const Icon(Icons.refresh),
                      label: Text(tr('Reconnect', 'إعادة الاتصال')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
    .toIso8601String()
    .substring(11, 19);

class _Candles extends CustomPainter {
  _Candles(this.closed, this.forming, this.widthMs, this.colors);
  final List<Ep40Candle> closed;
  final Ep40Candle? forming;
  final int widthMs;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = [...closed, if (forming != null) forming!];
    if (rows.isEmpty || size.width < 12 || size.height < 16) return;
    final step = math.min(15.0, size.width / (rows.length + 2));
    final low = rows.map((r) => r.low).reduce(math.min);
    final high = rows.map((r) => r.high).reduce(math.max);
    double y(double price) => high == low
        ? size.height / 2
        : 8 + (high - price) / (high - low) * (size.height - 16);
    final grid = Paint()..color = colors.outlineVariant;
    for (var i = 1; i < 4; i++) {
      final h = size.height * i / 4;
      canvas.drawLine(Offset(0, h), Offset(size.width, h), grid);
    }
    final pen = Paint()..strokeWidth = 1.2;
    for (var i = 0; i < rows.length; i++) {
      final bar = rows[i];
      final x = size.width - (rows.length - i) * step;
      if (i > 0 && rows[i - 1].timestamp + widthMs != bar.timestamp) {
        // Mark discontinuities, never interpolate through a gap.
        final split = x - step / 2;
        canvas.drawLine(Offset(split, 0), Offset(split, size.height), grid);
      }
      pen.color = bar.close >= bar.open ? colors.primary : colors.error;
      canvas.drawLine(Offset(x, y(bar.high)), Offset(x, y(bar.low)), pen);
      final top = y(math.max(bar.open, bar.close));
      final bottom = y(math.min(bar.open, bar.close));
      pen.style = identical(bar, forming)
          ? PaintingStyle.stroke
          : PaintingStyle.fill;
      canvas.drawRect(
        Rect.fromLTRB(x - step * .3, top, x + step * .3,
            math.max(top + 1.5, bottom)),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_Candles oldDelegate) =>
      oldDelegate.closed != closed ||
      oldDelegate.forming != forming ||
      oldDelegate.colors != colors ||
      oldDelegate.widthMs != widthMs;
}
