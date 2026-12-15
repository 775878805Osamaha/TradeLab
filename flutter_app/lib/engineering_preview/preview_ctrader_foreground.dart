// An opaque quote capability is not an OAuth token or an account JWT.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

const _host = 'tradelab-ctrader-preview-ro.vercel.app';
const _maxQuoteAgeMs = 5000;
const _maxDisplayMs = 3000;
final _ticketShape = RegExp(r'^[a-zA-Z0-9_-]{43}$');

final class PreviewQuoteCapability {
  PreviewQuoteCapability({
    required this.symbol,
    required this.ticket,
    required this.expires,
  }) {
    if (symbol < 1 ||
        symbol > 9007199254740991 ||
        !_ticketShape.hasMatch(ticket)) {
      throw const FormatException('Invalid quote capability');
    }
  }
  final int symbol;
  final String ticket;
  final DateTime expires;
  Uri get endpoint => Uri(
        scheme: 'wss',
        host: _host,
        path: '/v1/owner-read/quotes',
        queryParameters: {'symbol': '$symbol'},
      );
}

final class PreviewBidAsk {
  const PreviewBidAsk(
    this.utcMs,
    this.bid,
    this.ask,
    this.spread,
    this.gapUnverified,
  );
  final int utcMs;
  final num bid, ask, spread;
  final bool gapUnverified;

  static PreviewBidAsk? decode(Object? frame, int symbol, int nowUtcMs) {
    if (frame is! String || frame.length > 1024) return null;
    try {
      final value = jsonDecode(frame);
      if (value is! Map<String, dynamic> ||
          value['type'] != 'quote' ||
          value['symbol'] != symbol) return null;
      final timestamp = value['timestamp'];
      final bid = value['bid'], ask = value['ask'], spread = value['spread'];
      final gap = value['gapUnverified'];
      if (timestamp is! int ||
          timestamp > nowUtcMs + 1000 ||
          timestamp <= nowUtcMs - _maxQuoteAgeMs ||
          gap is! bool ||
          bid is! num ||
          ask is! num ||
          spread is! num ||
          !bid.isFinite ||
          !ask.isFinite ||
          !spread.isFinite ||
          bid <= 0 ||
          ask < bid ||
          spread < 0 ||
          ((ask - bid) - spread).abs() > 1e-7 * (ask - bid).abs() + 1e-10) {
        return null;
      }
      return PreviewBidAsk(timestamp, bid, ask, spread, gap);
    } on FormatException {
      return null;
    }
  }
}

/// Renew shortly before expiry only for a healthy lease with enough runway.
Duration? previewQuoteRenewalDelay(DateTime expires, DateTime now) {
  final left = expires.difference(now);
  if (left < const Duration(seconds: 20)) return null;
  return left - const Duration(seconds: 5);
}

typedef PreviewQuoteDial = Future<WebSocket> Function(PreviewQuoteCapability);
Future<WebSocket> _dial(PreviewQuoteCapability grant) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  // WebSocket.connect's upgrade request must not forward our bearer to a
  // redirect target; WebSocket.connect uses HttpClientRequest defaults.
  final noRedirect = _NoRedirectSocketClient(http);
  try {
    return await WebSocket.connect(
      grant.endpoint.toString(),
      headers: {'Authorization': 'Bearer ${grant.ticket}'},
      customClient: noRedirect,
    );
  } finally {
    http.close();
  }
}

final class _NoRedirectSocketClient implements HttpClient {
  _NoRedirectSocketClient(this.client);
  final HttpClient client;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A display-only feed. Mount in the active chart and update [capability]
/// when account/symbol changes; pass null on disconnect or consent expiry.
class PreviewCTraderForeground extends StatefulWidget {
  const PreviewCTraderForeground({
    super.key,
    required this.capability,
    required this.builder,
    this.dial,
  });
  final PreviewQuoteCapability? capability;
  final Widget Function(BuildContext, PreviewBidAsk?) builder;
  final PreviewQuoteDial? dial;

  @override
  State<PreviewCTraderForeground> createState() =>
      _PreviewCTraderForegroundState();
}

class _PreviewCTraderForegroundState extends State<PreviewCTraderForeground>
    with WidgetsBindingObserver {
  WebSocket? _socket;
  Future<void>? _closing;
  bool _opening = false;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry, _expiry, _freshness;
  PreviewBidAsk? _quote;
  int _generation = 0, _attempt = 0;
  int? _watermark;
  bool _active = false;

  bool _current(int stamp) => mounted && _active && _generation == stamp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _active =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _reset();
  }

  @override
  void didUpdateWidget(covariant PreviewCTraderForeground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.capability, oldWidget.capability)) _reset();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed;
    if (_active == next) return;
    _active = next;
    setState(_reset);
  }

  void _dropSocket() {
    _retry?.cancel();
    _freshness?.cancel();
    final sub = _sub;
    final socket = _socket;
    _sub = null;
    _socket = null;
    if (sub != null) unawaited(sub.cancel());
    if (socket != null) {
      final closed = socket.close().then<void>(
            (_) {},
            onError: (Object _, StackTrace __) {},
          );
      _closing = closed;
      unawaited(
        closed.whenComplete(() {
          if (identical(_closing, closed)) _closing = null;
        }),
      );
    }
  }

  void _reset() {
    _generation++;
    _expiry?.cancel();
    _dropSocket();
    _quote = null;
    _watermark = null;
    _attempt = 0;
    final capability = widget.capability;
    if (!_active || capability == null) return;
    final left = capability.expires.difference(DateTime.now());
    if (left <= Duration.zero) return;
    _expiry = Timer(left, () {
      if (!mounted) return;
      setState(() {
        _generation++;
        _dropSocket();
        _quote = null;
      });
    });
    unawaited(_connect(_generation, capability));
  }

  Future<void> _connect(int stamp, PreviewQuoteCapability grant) async {
    if (!_current(stamp) || !grant.expires.isAfter(DateTime.now())) return;
    try {
      if (_closing case final closing?) {
        await closing.timeout(const Duration(seconds: 5));
      }
      if (!_current(stamp) || !grant.expires.isAfter(DateTime.now())) return;
      if (_opening) {
        _retire(stamp, grant);
        return;
      }
      _opening = true;
      final pending = Future<WebSocket>.sync(
        () => (widget.dial ?? _dial)(grant),
      );
      var accepted = true;
      Future<void>? retirement;
      bool canAccept() =>
          accepted && _current(stamp) && grant.expires.isAfter(DateTime.now());
      Future<void> retireUpgrade(WebSocket socket) =>
          retirement ??= Future<void>.sync(() async {
            try {
              await socket.close();
            } on Exception {
              // A disconnected socket may have already retired at transport.
            }
          });
      unawaited(
        pending.then<void>(
          (lateSocket) async {
            if (!canAccept()) await retireUpgrade(lateSocket);
            _opening = false;
          },
          onError: (Object _, StackTrace __) {
            _opening = false;
          },
        ),
      );
      final socket = await pending.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          accepted = false;
          throw TimeoutException('Quote upgrade');
        },
      );
      if (!canAccept()) {
        await retireUpgrade(socket);
        return;
      }
      _socket = socket;
      _sub = socket.listen(
        (Object? message) {
          if (!_current(stamp) || !identical(_socket, socket)) return;
          final nowUtcMs = DateTime.now().millisecondsSinceEpoch;
          final quote = PreviewBidAsk.decode(message, grant.symbol, nowUtcMs);
          if (quote == null ||
              (_watermark != null && quote.utcMs < _watermark!)) return;
          _watermark = quote.utcMs;
          setState(() => _quote = quote);
          _freshness?.cancel();
          // Transport latency must not extend the source freshness window.
          final timeLeftMs = quote.utcMs + _maxQuoteAgeMs - nowUtcMs;
          _freshness = Timer(
            Duration(milliseconds: timeLeftMs.clamp(0, _maxDisplayMs)),
            () {
              if (_current(stamp)) setState(() => _quote = null);
            },
          );
        },
        onDone: () {
          if (!_current(stamp) || !identical(_socket, socket)) return;
          _retire(stamp, grant, terminal: socket.closeCode == 1008);
        },
        onError: (Object _) {
          if (_current(stamp) && identical(_socket, socket))
            _retire(stamp, grant);
        },
      );
    } on Exception {
      if (_current(stamp)) _retire(stamp, grant);
    }
  }

  void _retire(
    int stamp,
    PreviewQuoteCapability grant, {
    bool terminal = false,
  }) {
    _dropSocket();
    setState(() => _quote = null);
    if (!terminal && _attempt < 3) {
      _retry = Timer(
        Duration(milliseconds: 500 << _attempt++),
        () => unawaited(_connect(stamp, grant)),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _quote);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _expiry?.cancel();
    _dropSocket();
    super.dispose();
  }
}
