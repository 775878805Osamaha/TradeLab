import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import 'preview34_closed_candles.dart';

const _spotFreshnessMs = 4000;

bool _sameSpotCandle(TradeCandle a, TradeCandle b) =>
    a.open == b.open &&
    a.high == b.high &&
    a.low == b.low &&
    a.close == b.close &&
    a.sourceVolume == b.sourceVolume;


/// Preview-only, opt-in. Never use this stream for simulated executions on
/// forming bars or for an active Replay run.
final class Preview34LivePair {
  Preview34LivePair(this.symbol, this.interval) {
    if (!supports(symbol, interval)) {
      throw ArgumentError('Unsupported Preview Spot stream');
    }
  }

  final TradeSymbol symbol;
  final String interval;

  static bool supports(TradeSymbol symbol, String interval) =>
      symbol.source == TradeSource.binance &&
      symbol.kind == InstrumentKind.crypto &&
      const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code) &&
      preview34Timeframes.containsKey(interval);

  int get durationMs => preview34Timeframes[interval]! * 60000;
  String get wireInterval => interval == '1D' ? '1d' : interval;
  Uri get endpoint => Uri(
        scheme: 'wss',
        host: 'stream.binance.com',
        port: 443,
        path: '/ws/${symbol.code.toLowerCase()}@kline_$wireInterval',
      );
}

abstract interface class Preview34LiveSocket {
  Stream<Object?> get messages;
  Future<void> close();
}

/// The SDK can reconstruct a URL with an explicit empty fragment ("#").
/// Match the actual HTTPS request target, still rejecting any parameters,
/// credentials, meaningful fragment, host, port or path change.
bool permitsPreview34SpotUpgrade(String method, Uri actual, Uri expected) =>
    method == 'GET' &&
    actual.scheme == 'https' &&
    actual.host == expected.host &&
    actual.port == expected.port &&
    actual.path == expected.path &&
    actual.userInfo.isEmpty &&
    actual.query.isEmpty &&
    actual.fragment.isEmpty;

/// The SDK's own upgrade code validates the protocol/accept nonce; enforce
/// one exact HTTPS destination and disallow redirect before the SDK sends it.
final class _SingleUpgradeHttpClient implements HttpClient {
  _SingleUpgradeHttpClient(this.expected, this.delegate);
  final Uri expected;
  final HttpClient delegate;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (!permitsPreview34SpotUpgrade(method, url, expected)) {
      throw const HttpException('Unapproved WebSocket upgrade');
    }
    return (await delegate.openUrl(method, url))..followRedirects = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _NativeLiveSocket implements Preview34LiveSocket {
  _NativeLiveSocket(this.socket);
  final WebSocket socket;
  @override
  Stream<Object?> get messages => socket;

  @override
  Future<void> close() async {
    await socket.close(WebSocketStatus.goingAway);
  }
}

Future<Preview34LiveSocket> openPreview34LiveSocket(
  Preview34LivePair pair, {
  Future<void>? cancel,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..idleTimeout = const Duration(seconds: 3);
  var succeeded = false;
  try {
    final upgrade = WebSocket.connect(
      pair.endpoint.toString(),
      compression: CompressionOptions.compressionOff,
      customClient: _SingleUpgradeHttpClient(
        pair.endpoint.replace(scheme: 'https'),
        client,
      ),
    );
    var retired = false;
    unawaited(upgrade.then<void>((socket) {
      if (retired) {
        unawaited(socket.close().then<void>((_) {}, onError: (_) {}));
      }
    }, onError: (_) {}));
    final waiting = cancel == null
        ? upgrade
        : Future.any<WebSocket>([
            upgrade,
            cancel.then<WebSocket>((_) {
              if (!succeeded) {
                retired = true;
                client.close(force: true);
              }
              throw StateError('Preview Spot WebSocket upgrade cancelled');
            }),
          ]);
    final socket = await waiting.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        retired = true;
        throw TimeoutException('Preview Spot WebSocket upgrade timed out');
      },
    );
    succeeded = true;
    return _NativeLiveSocket(socket);
  } finally {
    client.close(force: !succeeded);
  }
}

final class Preview34LiveTick {
  const Preview34LiveTick(
      this.bar, this.providerMs, this.trades, this.finalBar);
  final MarketBar bar;
  final int providerMs;
  final int trades;
  final bool finalBar;

  static Preview34LiveTick? decode(
    Object? raw,
    Preview34LivePair pair,
    int localMs,
  ) {
    if (raw is! String || raw.length > 8192) {
      throw const FormatException('Invalid Spot stream envelope');
    }
    final message = jsonDecode(raw);
    if (message is! Map ||
        message['e'] != 'kline' ||
        message['s'] != pair.symbol.code ||
        message['E'] is! int ||
        message['k'] is! Map) {
      throw const FormatException('Unexpected Spot event');
    }
    final event = message['E'] as int;
    // Exactly at the deadline there is no remaining time to publish this tick.
    if (event <= localMs - _spotFreshnessMs) return null;
    if (event > localMs + 1000) {
      throw const FormatException('Spot provider clock ahead');
    }
    final k = message['k'] as Map;
    final open = k['t'];
    final close = k['T'];
    final finalBar = k['x'];
    final trades = k['n'];
    final duration = pair.durationMs;
    if (k['s'] != pair.symbol.code ||
        k['i'] != pair.wireInterval ||
        open is! int ||
        open < 0 ||
        open % duration != 0 ||
        close != open + duration - 1 ||
        finalBar is! bool ||
        trades is! int ||
        trades < 0 ||
        event < open ||
        (finalBar ? event < open + duration - 1 : event >= open + duration)) {
      throw const FormatException('Spot candle clock or context mismatch');
    }
    double number(String key) {
      final value = k[key];
      final parsed =
          value is String && value.length <= 64 ? double.tryParse(value) : null;
      if (parsed == null || !parsed.isFinite || parsed < 0) {
        throw const FormatException('Invalid Spot candle numeric field');
      }
      return parsed;
    }

    final bar = MarketBar(
      open,
      TradeCandle(
        number('o'),
        number('h'),
        number('l'),
        number('c'),
        sourceVolume: number('v'),
      ),
    );
    validateBars([bar]);
    return Preview34LiveTick(bar, event, trades, finalBar);
  }
}

/// A final/exchange-confirmed chart window and an explicitly separate quote.
final class Preview34LiveLedger {
  Preview34LiveLedger(this.pair, List<MarketBar> verifiedClosed)
      : _closed = List.unmodifiable(verifiedClosed) {
    if (_closed.isEmpty || _closed.length > 256) {
      throw const FormatException('Invalid verified candle count');
    }
    validateBars(_closed);
    for (var i = 0; i < _closed.length; i++) {
      final t = _closed[i].timestamp;
      if (t % pair.durationMs != 0 ||
          (i > 0 && t != _closed[i - 1].timestamp + pair.durationMs)) {
        throw const FormatException('Unaligned verified candles');
      }
    }
  }

  final Preview34LivePair pair;
  List<MarketBar> _closed;
  List<MarketBar> get closed => _closed;
  Preview34LiveTick? _forming;
  int? _lastAcceptedProviderMs;
  Preview34LiveTick? get forming => _forming;

  /// Returns false for stale, duplicate, or nonmonotonic observations.
  /// A missing interval raises a hard resynchronization boundary.
  bool add(Preview34LiveTick tick) {
    final expected = _closed.last.timestamp + pair.durationMs;
    final t = tick.bar.timestamp;
    if (t < expected) {
      // REST commonly includes the last closed candle before the new socket
      // sends that candle's final update. Check this overlap in both
      // directions: a duplicate is harmless, a disagreement requires a
      // resync. Do not compare a forming update or any out-of-window bar.
      final offset = _closed.last.timestamp - t;
      if (tick.finalBar && offset >= 0 && offset % pair.durationMs == 0) {
        final i = _closed.length - 1 - offset ~/ pair.durationMs;
        if (i >= 0 && !_sameSpotCandle(_closed[i].candle, tick.bar.candle)) {
          throw const FormatException('Spot final contradicts confirmed history');
        }
      }
      return false;
    }
    if (t > expected) throw const FormatException('Missed Spot candle close');
    final lastProviderMs = _lastAcceptedProviderMs;
    if (lastProviderMs != null && tick.providerMs < lastProviderMs) return false;
    final previous = _forming;
    if (previous != null) {
      if (tick.trades < previous.trades) {
        // A stale forming fragment can be ignored, but a chronologically
        // current final cannot close a candle with fewer accumulated trades.
        // Retire the quote immediately; waiting for expiry can display a
        // forming candle that the transport claims is already final.
        if (tick.finalBar) {
          throw const FormatException('Spot final regressed cumulative trades');
        }
        return false;
      }
      // The wire kline is cumulative, including its closing update. An
      // admissible observation that contradicts the current candle must not
      // renew freshness or be committed to history. Restart from REST.
      final before = previous.bar.candle;
      final after = tick.bar.candle;
      final oldVolume = before.sourceVolume;
      final newVolume = after.sourceVolume;
      if (after.open != before.open ||
          after.high < before.high ||
          after.low > before.low ||
          oldVolume == null ||
          newVolume == null ||
          newVolume < oldVolume ||
          (tick.trades == previous.trades && !_sameSpotCandle(before, after))) {
        throw const FormatException('Contradictory cumulative Spot candle');
      }
      if (!tick.finalBar &&
          tick.providerMs == previous.providerMs &&
          tick.trades == previous.trades) {
        return false;
      }
    }
    _lastAcceptedProviderMs = tick.providerMs;
    if (tick.finalBar) {
      _closed = List.unmodifiable([
        ..._closed.skip(_closed.length == 256 ? 1 : 0),
        tick.bar,
      ]);
      _forming = null;
    } else {
      _forming = tick;
    }
    return true;
  }
}

enum Preview34LiveStatus { syncing, awaitingTick, fresh, stale }

typedef Preview34SnapshotLoader = Future<List<MarketBar>> Function();
typedef Preview34SocketLoader = Future<Preview34LiveSocket> Function(
  Preview34LivePair pair,
);
typedef Preview34LiveState = ({
  Preview34LiveStatus status,
  List<MarketBar>? closed,
  Preview34LiveTick? quote,
  int? recoveryMs,
});

/// Generation-fenced one-symbol connection. A disconnect or gap immediately
/// retires the quote. A new generation always fetches a fresh, independently
/// verified closed snapshot before accepting a streaming event.
final class Preview34LiveCandles {
  Preview34LiveCandles({
    required this.pair,
    required this.loadSnapshot,
    required this.report,
    this.openSocket,
    this.cancelSnapshot,
    DateTime Function()? clock,
    this.expiry = const Duration(seconds: 4),
    this.retry = const Duration(seconds: 1),
    this.joinDeadline = const Duration(seconds: 12),
  }) : _clock = clock ?? DateTime.now {
    if (joinDeadline <= Duration.zero ||
        joinDeadline > const Duration(seconds: 12)) {
      throw ArgumentError.value(joinDeadline, 'joinDeadline');
    }
  }

  final Preview34LivePair pair;
  final Preview34SnapshotLoader loadSnapshot;
  final void Function()? cancelSnapshot;
  final void Function(Preview34LiveState state) report;
  final Preview34SocketLoader? openSocket;
  final DateTime Function() _clock;
  final Duration expiry;
  final Duration retry;
  final Duration joinDeadline;
  final _recovery = Stopwatch();
  bool _active = false;
  int _generation = 0;
  int _failures = 0;
  Timer? _retry, _deadline, _stability;
  Completer<void>? _pendingUpgrade;
  bool _joining = false;
  Preview34LiveSocket? _socket;
  List<MarketBar>? _confirmed;
  StreamSubscription<Object?>? _subscription;

  bool _owns(int generation) => _active && _generation == generation;

  void start({List<MarketBar>? verifiedClosed}) {
    pause();
    _active = true;
    _failures = 0;
    _recovery.reset();
    unawaited(_join(++_generation, verifiedClosed));
  }

  void _emit(
    Preview34LiveStatus status, {
    List<MarketBar>? closed,
    Preview34LiveTick? quote,
    int? recoveryMs,
  }) =>
      report((
        status: status,
        closed: closed,
        quote: quote,
        recoveryMs: recoveryMs
      ));

  static Future<void> _quietClose(Preview34LiveSocket socket) async {
    try {
      await socket.close();
    } on Object {
      // A retired transport never regains ownership.
    }
  }

  void _retire() {
    _deadline?.cancel();
    _deadline = null;
    _stability?.cancel();
    _stability = null;
    final upgrade = _pendingUpgrade;
    _pendingUpgrade = null;
    upgrade?.complete();
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel().then<void>((_) {}, onError: (_) {}));
    }
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(_quietClose(socket));
  }

  /// Release the transport during an app suspension. Keep only the bounded
  /// confirmed snapshot of this fixed pair as evidence for the next join.
  /// Never keep the in-progress candle, the quote, or the old transport.
  void pause() {
    final wasActive = _active;
    _active = false;
    _generation++;
    _retry?.cancel();
    _retry = null;
    _retire();
    _joining = false;
    if (wasActive) cancelSnapshot?.call();
    _recovery.stop();
  }

  /// Full shutdown when the chart abandons this symbol/context.
  void stop() {
    pause();
    _confirmed = null;
  }

  void _expired(int generation) {
    if (!_owns(generation)) return;
    final next = ++_generation;
    final wasJoining = _joining;
    _joining = false;
    _retire();
    if (wasJoining) cancelSnapshot?.call();
    _emit(Preview34LiveStatus.stale);
    if (!_owns(next)) return;
    _beginRecovery();
    // A long outage cannot cause a request storm. A short-lived connection
    // also preserves the failure streak instead of resetting on one tick.
    final multiplier = 1 << (_failures < 4 ? _failures : 4);
    _failures++;
    _retry = Timer(retry * multiplier, () {
      if (_owns(next)) unawaited(_join(next, null));
    });
  }

  void _beginRecovery() {
    if (!_recovery.isRunning) {
      _recovery.reset();
      _recovery.start();
    }
  }

  void _arm(int generation, Duration duration) {
    _deadline?.cancel();
    _deadline = Timer(duration, () => _expired(generation));
  }

  /// Reconnect may forward to newer REST history, but never regress to a
  /// shorter horizon or silently revise a close from this feed session.
  /// Both windows are already validated and sorted; compare their overlap
  /// with a bounded reverse merge, without allocating a timestamp index.
  void _reconcileSnapshot(Preview34LiveLedger ledger) {
    final candidate = ledger.closed;
    final prior = _confirmed;
    if (prior == null) return;
    if (candidate.last.timestamp < prior.last.timestamp) {
      throw const FormatException('Spot snapshot regressed');
    }
    var i = prior.length - 1;
    var j = candidate.length - 1;
    while (i >= 0 && j >= 0) {
      final before = prior[i];
      final after = candidate[j];
      if (before.timestamp > after.timestamp) {
        i--;
      } else if (before.timestamp < after.timestamp) {
        j--;
      } else {
        if (!_sameSpotCandle(before.candle, after.candle)) {
          throw const FormatException('Spot snapshot contradicts confirmed history');
        }
        i--;
        j--;
      }
    }
    // A valid current window can be shorter than the last confirmed one.
    // Preserve only the contiguous, independently confirmed older prefix,
    // after validating every common bar. Never splice across a missing bar.
    final first = candidate.first.timestamp;
    if (first <= prior.last.timestamp + pair.durationMs) {
      var end = 0;
      while (end < prior.length && prior[end].timestamp < first) {
        end++;
      }
      final excess = end + candidate.length - 256;
      final start = excess > 0 ? excess : 0;
      if (end > start) {
        ledger._closed = List.unmodifiable([
          ...prior.getRange(start, end),
          ...candidate,
        ]);
      }
    }
  }

  Future<void> _join(int generation, List<MarketBar>? verifiedClosed) async {
    try {
      _emit(Preview34LiveStatus.syncing);
      if (!_owns(generation)) return;
      _joining = true;
      // One budget covers both REST and the upgrade, even when an injected
      // loader stalls and fails to honor its own cancellation.
      _arm(generation, joinDeadline);
      final joinClock = Stopwatch()..start();
      late Preview34LiveLedger ledger;
      // Start the public REST verification and the exact WebSocket upgrade
      // together. Install the socket listener as soon as the transport exists,
      // but discard pre-verification packets without buffering or parsing them.
      void Function(Object?)? ingest;
      Future<void> attachTransport() async {
        final stopUpgrade = Completer<void>();
        _pendingUpgrade = stopUpgrade;
        final open = openSocket;
        final socket = await (open == null
            ? openPreview34LiveSocket(pair, cancel: stopUpgrade.future)
            : open(pair));
        if (!_owns(generation)) {
          await _quietClose(socket);
          return;
        }
        _pendingUpgrade = null;
        stopUpgrade.complete();
        _socket = socket;
        _subscription = socket.messages.listen(
          (event) => ingest?.call(event),
          onError: (Object _) => _expired(generation),
          onDone: () => _expired(generation),
        );
      }

      Future<void> verifySnapshot() async {
        final candidate = Preview34LiveLedger(
          pair,
          verifiedClosed ?? await loadSnapshot(),
        );
        if (!_owns(generation)) return;
        _reconcileSnapshot(candidate);
        ledger = candidate;
      }

      await Future.wait<void>([
        verifySnapshot(),
        attachTransport(),
      ], eagerError: true);
      if (!_owns(generation)) return;
      _joining = false;
      _confirmed = ledger.closed;
      _emit(Preview34LiveStatus.awaitingTick, closed: ledger.closed);
      if (!_owns(generation)) return;
      _arm(generation, expiry);
      var acceptedTick = false;
      var reanchorAttempted = false;
      var reanchorPending = false;
      int? reanchorProviderFence;

      void publish(Preview34LiveTick tick, int now) {
        if (!ledger.add(tick)) return;
        reanchorProviderFence = null;
        acceptedTick = true;
        if (tick.finalBar) _confirmed = ledger.closed;
        final validForMs = _spotFreshnessMs - (now - tick.providerMs);
        final validFor = Duration(milliseconds: validForMs);
        _arm(generation, validFor < expiry ? validFor : expiry);
        int? recoveryMs;
        if (_recovery.isRunning) {
          _recovery.stop();
          recoveryMs = _recovery.elapsedMilliseconds;
        }
        // A single tick can be genuine even on a flapping connection.
        // Publish it while fresh, but require one full freshness window
        // without a disconnect, gap or expiry before resetting backoff.
        if (_failures > 0 && _stability == null) {
          _stability = Timer(const Duration(milliseconds: _spotFreshnessMs), () {
            if (_owns(generation)) {
              _failures = 0;
              _stability = null;
            }
          });
        }
        _emit(
          Preview34LiveStatus.fresh,
          closed: tick.finalBar ? ledger.closed : null,
          quote: tick,
          recoveryMs: recoveryMs,
        );
      }

      Future<void> reanchor(int missingOpen, int triggerProviderMs) async {
        try {
          final recoveringLive = acceptedTick;
          final repairClock = recoveringLive ? (Stopwatch()..start()) : joinClock;
          final repairBudget = recoveringLive && expiry < joinDeadline
              ? expiry
              : joinDeadline;
          final remaining = repairBudget - repairClock.elapsed;
          if (remaining <= Duration.zero) {
            _expired(generation);
            return;
          }
          reanchorAttempted = true;
          reanchorPending = true;
          _joining = true;
          // Bridge exactly one missing close, once per transport. A gap after
          // publication invalidates the quote and the stability timer before
          // any I/O; retain only the already confirmed closed window. Initial
          // re-anchors keep the original join budget.
          if (recoveringLive) {
            _stability?.cancel();
            _stability = null;
            _beginRecovery();
            _emit(Preview34LiveStatus.stale);
            if (!_owns(generation)) return;
          }
          _arm(generation, remaining);
          final replacement = Preview34LiveLedger(pair, await loadSnapshot());
          if (!_owns(generation)) return;
          if (repairClock.elapsed >= repairBudget) {
            _expired(generation);
            return;
          }
          _reconcileSnapshot(replacement);
          if (replacement.closed.last.timestamp != missingOpen) {
            throw const FormatException('Spot re-anchor did not bridge close');
          }
          final forming = ledger.forming?.bar.candle;
          final confirmed = replacement.closed.last.candle;
          if (forming != null &&
              (forming.open != confirmed.open ||
                  forming.high > confirmed.high ||
                  forming.low < confirmed.low ||
                  forming.sourceVolume == null ||
                  confirmed.sourceVolume == null ||
                  forming.sourceVolume! > confirmed.sourceVolume!)) {
            throw const FormatException('Spot re-anchor contradicts forming candle');
          }
          replacement._lastAcceptedProviderMs = ledger._lastAcceptedProviderMs;
          final verifiedAt = _clock().millisecondsSinceEpoch;
          // Reject the gap trigger or an older provider event even if the
          // transport delivers it again after REST. For an established feed,
          // additionally require its next live event to post-date recovery
          // on the same clock used for quote freshness.
          reanchorProviderFence = recoveringLive && verifiedAt > triggerProviderMs
              ? verifiedAt
              : triggerProviderMs;
          ledger = replacement;
          _confirmed = replacement.closed;
          reanchorPending = false;
          _joining = false;
          _emit(Preview34LiveStatus.awaitingTick, closed: replacement.closed);
          if (!_owns(generation)) return;
          // No buffered/triggering packet can become the first quote. Its
          // exchange age may have expired while REST was in progress; wait
          // for a newly arriving independently validated event instead.
          _arm(generation, expiry);
        } on Object {
          _expired(generation);
        }
      }

      ingest = (event) {
        if (!_owns(generation) || reanchorPending) return;
        try {
          final now = _clock().millisecondsSinceEpoch;
          final tick = Preview34LiveTick.decode(event, pair, now);
          if (tick == null) return;
          final fence = reanchorProviderFence;
          if (fence != null && tick.providerMs <= fence) return;
          final next = ledger.closed.last.timestamp + pair.durationMs;
          if (!reanchorAttempted &&
              tick.bar.timestamp == next + pair.durationMs) {
            unawaited(reanchor(next, tick.providerMs));
            return;
          }
          publish(tick, now);
        } on Object {
          _expired(generation);
        }
      };
    } on Object {
      _expired(generation);
    }
  }
}
