import 'dart:async';
import 'dart:io';

import 'preview34_market_table.dart';
import 'preview34_spot_ticker_wire.dart';

enum PreviewTickerStatus {
  inactive,
  connecting,
  live,
  reconnecting,
  snapshotsOnly,
  blocked
}

abstract interface class PreviewTickerSocket {
  Stream<Object?> get messages;
  Future<void> close();
}

typedef PreviewTickerOpener = Future<PreviewTickerSocket> Function(
  Preview34TickerPlan plan,
  Future<void> cancelled,
);
typedef PreviewTickerStateChanged = void Function(
    PreviewTickerStatus state, PreviewSpotFailure? failure);

/// Uses the platform's verified TLS and WebSocket handshake and one canonical
/// request. Do not mix this origin or its failure policy with candle sockets.
final class _TickerUpgradeClient implements HttpClient {
  _TickerUpgradeClient(this.plan, this.delegate);
  final Preview34TickerPlan plan;
  final HttpClient delegate;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (!plan.permitsUpgrade(method, url)) {
      throw const HttpException('Unapproved public Spot ticker request');
    }
    return (await delegate.openUrl(method, url))..followRedirects = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _TickerSocket implements PreviewTickerSocket {
  _TickerSocket(this._socket);
  final WebSocket _socket;
  @override
  Stream<Object?> get messages => _socket;

  @override
  Future<void> close() async => _socket.close(WebSocketStatus.goingAway);
}

Future<PreviewTickerSocket> openPreviewTickerSocket(
    Preview34TickerPlan plan, Future<void> cancelled) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..idleTimeout = const Duration(seconds: 4);
  var retired = false;
  var transferred = false;
  final websocket = WebSocket.connect(
    plan.destination.toString(),
    customClient: _TickerUpgradeClient(plan, client),
    compression: CompressionOptions.compressionOff,
    maxPayloadLength: Preview34TickerPlan.maxEventBytes,
  );
  unawaited(websocket.then<void>((socket) {
    if (retired) unawaited(socket.close().then<void>((_) {}, onError: (_) {}));
  }, onError: (_) {}));
  try {
    final socket = await Future.any([
      websocket,
      cancelled.then<WebSocket>((_) {
        if (!transferred) {
          retired = true;
          client.close(force: true);
        }
        throw const PreviewSpotFailure(PreviewSpotFailureKind.network);
      }),
    ]).timeout(const Duration(seconds: 5));
    transferred = true;
    return _TickerSocket(socket);
  } on WebSocketException catch (error) {
    throw PreviewSpotFailure(switch (error.httpStatusCode) {
      403 || 451 => PreviewSpotFailureKind.access,
      418 || 429 => PreviewSpotFailureKind.rateLimit,
      _ => PreviewSpotFailureKind.network,
    });
  } on TimeoutException {
    throw const PreviewSpotFailure(PreviewSpotFailureKind.timeout);
  } finally {
    if (!transferred) retired = true;
    client.close(force: !transferred);
  }
}

final class _TickerLease {
  _TickerLease(this.plan);
  final Preview34TickerPlan plan;
  // Automatic reconnects resume this exact subscription. A replay from
  // the previous socket must not re-arm the watchdog or signal recovery.
  late final wire = Preview34TickerWire(plan);
  final cancelled = Completer<void>();
  PreviewTickerSocket? socket;
  StreamSubscription<Object?>? subscription;
  Completer<void>? opening;
  Timer? silence, batch, retry, verifiedRecovery;
  var retries = 0;
  final pending = <String, PreviewMarketStat>{};
  bool verified = false;
}

/// A visible scope owns one revocable subscription. UI publication is capped
/// to one batch per interval, independent of frame count or symbol count.
final class Preview34TickerFeed {
  Preview34TickerFeed({
    required this.onBatch,
    required this.onState,
    this.open = openPreviewTickerSocket,
    int Function()? clock,
    this.batchInterval = const Duration(milliseconds: 500),
    this.idleLimit = const Duration(seconds: 8),
    this.retryBase = const Duration(seconds: 2),
    this.stableRecovery = const Duration(seconds: 24),
  }) : _clock = clock ?? _systemClock;

  final void Function(Map<String, PreviewMarketStat>) onBatch;
  final PreviewTickerStateChanged onState;
  final PreviewTickerOpener open;
  final int Function() _clock;
  final Duration batchInterval, idleLimit, retryBase, stableRecovery;

  static int _systemClock() => DateTime.now().millisecondsSinceEpoch;

  // Typical combined traffic is at most one ticker/sec/symbol. Leave a
  // margin for frame bursts but bound main-isolate validation work.
  static const _framesPerSecond = Preview34TickerPlan.limit * 6;

  _TickerLease? _active;
  PreviewSpotFailure? _providerPause;
  Future<void> _drained = Future<void>.value();
  bool _disposed = false;

  bool _owns(_TickerLease lease) => !_disposed && identical(_active, lease);

  void start(Preview34TickerPlan plan, {bool manual = false}) {
    if (_disposed) return;
    if (manual) _providerPause = null;
    if (_providerPause case final failure?) {
      onState(PreviewTickerStatus.blocked, failure);
      return;
    }
    if (_active?.plan.destination == plan.destination && !manual) return;
    _retire();
    final next = _TickerLease(plan);
    _active = next;
    onState(PreviewTickerStatus.connecting, null);
    // A cold quote page cannot start a socket ahead of a retiring handshake
    // or retired subscription's close request.
    unawaited(_drained.then((_) => _connect(next)));
  }

  void stop() {
    if (_active == null) return;
    _retire();
    if (!_disposed) onState(PreviewTickerStatus.inactive, null);
  }

  void dispose() {
    _disposed = true;
    _retire();
  }

  void _retire() {
    final old = _active;
    _active = null;
    if (old == null) return;
    if (!old.cancelled.isCompleted) old.cancelled.complete();
    old.retry?.cancel();
    _drain(old);
    if (old.opening case final pending?) {
      _drained = _drained.then((_) => pending.future);
    }
  }

  void _drain(_TickerLease lease) {
    lease.silence?.cancel();
    lease.batch?.cancel();
    lease.verifiedRecovery?.cancel();
    lease.verifiedRecovery = null;
    lease.silence = null;
    lease.batch = null;
    lease.pending.clear();
    final sub = lease.subscription, socket = lease.socket;
    lease.subscription = null;
    lease.socket = null;
    if (sub != null || socket != null) {
      _drained = _drained.then((_) async {
        try {
          if (sub != null)
            await sub.cancel().timeout(const Duration(seconds: 1));
        } on Object {
          // No retired stream can publish.
        }
        try {
          if (socket != null)
            await socket.close().timeout(const Duration(seconds: 1));
        } on Object {
          // Closing must not keep an invisible quote scope alive.
        }
      });
    }
  }

  Future<void> _connect(_TickerLease lease) async {
    if (!_owns(lease)) return;
    final opening = lease.opening = Completer<void>();
    PreviewTickerSocket socket;
    try {
      socket = await open(lease.plan, lease.cancelled.future);
    } on Object catch (error) {
      final failure = error is PreviewSpotFailure
          ? error
          : const PreviewSpotFailure(PreviewSpotFailureKind.network);
      // Access/rate limiting belongs to the provider, not to a page address.
      // A late refusal retires even a successor for this same origin.
      if (failure.requiresManualRetry && !_disposed) {
        _providerPause = failure;
        _retire();
        onState(PreviewTickerStatus.blocked, failure);
      } else if (_owns(lease)) {
        _failed(lease, failure);
      }
      opening.complete();
      lease.opening = null;
      return;
    }
    if (!_owns(lease)) {
      try {
        await socket.close().timeout(const Duration(seconds: 1));
      } on Object {}
      opening.complete();
      lease.opening = null;
      return;
    }
    opening.complete();
    lease.opening = null;
    lease.socket = socket;
    lease.verified = false;
    final wire = lease.wire;
    final rate = Stopwatch()..start();
    var second = 0, frames = 0;

    void fail(PreviewSpotFailureKind kind) {
      if (_owns(lease) && identical(lease.socket, socket)) {
        _failed(lease, PreviewSpotFailure(kind));
      }
    }

    void heartbeat() {
      lease.silence?.cancel();
      lease.silence =
          Timer(idleLimit, () => fail(PreviewSpotFailureKind.timeout));
    }

    heartbeat();
    lease.subscription = socket.messages.listen((payload) {
      if (!_owns(lease) || !identical(lease.socket, socket)) return;
      try {
        final elapsedSecond = rate.elapsedMilliseconds ~/ 1000;
        if (second != elapsedSecond) {
          second = elapsedSecond;
          frames = 0;
        }
        if (++frames > _framesPerSecond) {
          fail(PreviewSpotFailureKind.invalid);
          return;
        }
        final quote = wire.decode(payload, _clock());
        if (quote == null) return; // Stale packets do not reset the watchdog.
        heartbeat();
        if (!lease.verified) {
          lease.verified = true;
          if (lease.retries > 0) {
            // One healthy packet is insufficient to reset the retry budget.
            // A continuing, verified socket must first outlast repeated
            // watchdog windows. Closing or silence cancels this timer.
            lease.verifiedRecovery = Timer(stableRecovery, () {
              lease.verifiedRecovery = null;
              if (_owns(lease) && identical(lease.socket, socket)) {
                lease.retries = 0;
              }
            });
          }
          onState(PreviewTickerStatus.live, null);
          if (!_owns(lease)) return;
        }
        lease.pending[quote.symbol] = quote;
        lease.batch ??= Timer(batchInterval, () {
          lease.batch = null;
          if (!_owns(lease) || !identical(lease.socket, socket)) return;
          final now = _clock();
          final latest = Map<String, PreviewMarketStat>.unmodifiable({
            for (final item in lease.pending.entries)
              if (item.value.freshAt(now)) item.key: item.value,
          });
          lease.pending.clear();
          if (latest.isNotEmpty) onBatch(latest);
        });
      } on FormatException {
        fail(PreviewSpotFailureKind.invalid);
      }
    },
        onDone: () => fail(PreviewSpotFailureKind.network),
        onError: (Object _) => fail(PreviewSpotFailureKind.network),
        cancelOnError: true);
  }

  void _failed(_TickerLease lease, PreviewSpotFailure failure) {
    _drain(lease);
    if (lease.retries >= 2) {
      onState(PreviewTickerStatus.snapshotsOnly, failure);
      return;
    }
    final wait = retryBase * (1 << lease.retries);
    lease.retries++;
    onState(PreviewTickerStatus.reconnecting, failure);
    if (!_owns(lease)) return;
    lease.retry =
        Timer(wait, () => unawaited(_drained.then((_) => _connect(lease))));
  }
}
