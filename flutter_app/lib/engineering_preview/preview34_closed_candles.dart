import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../data/market_api.dart';
import '../data/tradelab_data.dart';

const preview34Timeframes = <String, int>{
  '1m': 1,
  '3m': 3,
  '5m': 5,
  '15m': 15,
  '30m': 30,
  '1h': 60,
  // Public Spot UTC klines. All supported hourly buckets divide a UTC day
  // exactly; do not put calendar-dependent weekly/monthly intervals here.
  '2h': 120,
  '4h': 240,
  '6h': 360,
  '8h': 480,
  '12h': 720,
  '1D': 1440,
};

const preview34ClosedCandleLimit = 256;
const preview34HistoryPageSize = 128;

/// One legitimate interval cutover may be recovered inside the same deadline.
final class _ClosedWindowAdvanced extends FormatException {
  const _ClosedWindowAdvanced(this.boundary)
      : super('Candle boundary changed during request');

  final int boundary;
}

/// Closed historical snapshot for the isolated chart, never a live quote.
final class Preview34ClosedCandles {
  Preview34ClosedCandles({
    http.Client? client,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  final http.Client _client;
  final DateTime Function() _clock;
  final Duration timeout;

  static const _bytesLimit = 128 * 1024;

  Completer<void>? _active;
  bool _closed = false;

  void cancel() {
    final active = _active;
    _active = null;
    if (active != null && !active.isCompleted) active.complete();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    cancel();
    _client.close();
  }

  /// `beforeUtcMs` pins an older, strictly adjacent closed page. The same
  /// provider clock, route, candle count and byte caps apply to every page.
  Future<List<MarketBar>> load(
    TradeSymbol symbol,
    String interval, {
    int? beforeUtcMs,
  }) =>
      _load(symbol, interval, beforeUtcMs: beforeUtcMs);

  /// Replay always pins endTime, including the latest confirmed boundary.
  /// A local/provider rollover cannot advance the requested prefix.
  Future<List<MarketBar>> loadReplayPageAt(
    TradeSymbol symbol,
    String interval,
    int closeUtcMs,
  ) =>
      _load(
        symbol,
        interval,
        beforeUtcMs: closeUtcMs,
        allowEqualBoundary: true,
      );

  Future<List<MarketBar>> _load(
    TradeSymbol symbol,
    String interval, {
    int? beforeUtcMs,
    bool allowEqualBoundary = false,
  }) async {
    final minutes = preview34Timeframes[interval];
    if (symbol.source != TradeSource.binance ||
        symbol.kind != InstrumentKind.crypto ||
        !const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code) ||
        minutes == null) {
      throw const MarketDataException('السوق غير متاح في المسار المعزول.');
    }
    if (_closed) throw StateError('Preview candle transport is closed');
    cancel();
    final active = _active = Completer<void>();
    try {
      final duration = minutes * 60000;
      final result = await Future.any([
        _readCurrentWindow(active, symbol, interval, duration, beforeUtcMs,
            allowEqualBoundary),
        active.future.then<List<MarketBar>>(
          (_) => throw StateError('Preview candle request cancelled'),
        ),
      ]).timeout(timeout);
      _requireCurrent(active);
      return result;
    } finally {
      if (identical(_active, active)) cancel();
    }
  }

  int _boundary(int duration) {
    final stamp = _clock().millisecondsSinceEpoch;
    return (stamp ~/ duration) * duration;
  }

  Future<List<MarketBar>> _readCurrentWindow(
    Completer<void> active,
    TradeSymbol symbol,
    String interval,
    int duration,
    int? beforeUtcMs,
    bool allowEqualBoundary,
  ) async {
    // Pin the last known closed boundary at each request start. A valid
    // response for yesterday's horizon cannot become today's snapshot.
    var boundary = _boundary(duration);
    if (boundary <= 0) throw const FormatException('Candle clock invalid');
    if (beforeUtcMs != null &&
        (beforeUtcMs <= 0 ||
            beforeUtcMs > boundary ||
            (beforeUtcMs == boundary && !allowEqualBoundary) ||
            beforeUtcMs % duration != 0)) {
      throw const FormatException('Historical candle cutoff invalid');
    }
    for (var attempt = 0;; attempt++) {
      _requireCurrent(active);
      final request = http.AbortableRequest(
        'GET',
        Uri.https('api.binance.com', '/api/v3/klines', {
          'symbol': symbol.code,
          'interval': interval == '1D' ? '1d' : interval,
          'limit':
              '${beforeUtcMs == null ? preview34ClosedCandleLimit : preview34HistoryPageSize}',
          'endTime': '${(beforeUtcMs ?? boundary) - 1}',
        }),
        abortTrigger: active.future,
      )
        ..followRedirects = false
        ..headers['accept'] = 'application/json'
        ..headers['cache-control'] = 'no-cache';
      try {
        return await _read(request, active, duration, boundary, beforeUtcMs);
      } on _ClosedWindowAdvanced catch (rollover) {
        // At most one re-anchor; neither response may relax the Date/shape
        // rules. The outer deadline and cancellation cover both attempts.
        // Network errors, ordinary stale caches, and provider failures never
        // enter this path.
        if (attempt != 0 ||
            rollover.boundary != boundary + duration ||
            _boundary(duration) != rollover.boundary) {
          rethrow;
        }
        boundary = rollover.boundary;
      }
    }
  }

  void _requireCurrent(Completer<void> active) {
    if (!identical(active, _active)) {
      throw StateError('Preview candle request superseded');
    }
  }

  Future<List<MarketBar>> _read(
    http.AbortableRequest request,
    Completer<void> active,
    int duration,
    int boundary,
    int? beforeUtcMs,
  ) async {
    final response = await _client.send(request);
    final stream = response.stream;
    if (!identical(active, _active) ||
        response.statusCode != 200 ||
        (response.contentLength ?? 0) > _bytesLimit) {
      await stream.listen(null).cancel();
      _requireCurrent(active);
      throw const MarketDataException('تعذر تحميل شموع Binance.');
    }
    // The kline closeTime is scheduled, not an exchange final flag. A
    // phone clock ahead of the provider must not make its live candle look
    // closed. Require a response-time witness from this fixed HTTPS route.
    final date = response.headers['date'];
    int? providerTime;
    if (date != null && date.length == 29) {
      try {
        providerTime = HttpDate.parse(date).millisecondsSinceEpoch;
      } on FormatException {
        // Untrusted/missing clock witnesses cannot authorize a snapshot.
      } on HttpException {
        // Same for an HTTP-date parsing failure.
      }
    }
    if (providerTime == null || providerTime < boundary) {
      await stream.listen(null).cancel();
      throw const FormatException('No matching provider clock witness');
    }
    if (providerTime - boundary >= duration) {
      await stream.listen(null).cancel();
      final current = _boundary(duration);
      if (current == boundary + duration &&
          providerTime >= current &&
          providerTime - current < duration) {
        throw _ClosedWindowAdvanced(current);
      }
      throw const FormatException('No matching provider clock witness');
    }
    final bytes = <int>[];
    final body = StreamIterator(stream);
    unawaited(active.future.then((_) => body.cancel()).catchError((
          Object _,
          StackTrace __,
        ) {}));
    try {
      while (await body.moveNext()) {
        _requireCurrent(active);
        final chunk = body.current;
        if (bytes.length + chunk.length > _bytesLimit) {
          throw const FormatException('Candle response too large');
        }
        bytes.addAll(chunk);
      }
    } finally {
      await body.cancel();
    }
    _requireCurrent(active);
    final current = _boundary(duration);
    if (current != boundary) {
      // Re-anchor only one interval forward. Larger jumps or a backwards
      // clock are not a valid recovery witness.
      if (current == boundary + duration) throw _ClosedWindowAdvanced(current);
      throw const FormatException('Candle boundary changed during request');
    }
    return _decode(
      jsonDecode(utf8.decode(bytes)),
      duration,
      beforeUtcMs ?? boundary,
      beforeUtcMs == null
          ? preview34ClosedCandleLimit
          : preview34HistoryPageSize,
    );
  }

  static List<MarketBar> _decode(
    Object? data,
    int duration,
    int boundary,
    int limit,
  ) {
    if (data is! List || data.isEmpty || data.length > limit) {
      throw const FormatException('Invalid candle batch size');
    }
    final bars = <MarketBar>[];
    int? previous;
    for (final row in data) {
      if (row is! List ||
          row.length != 12 ||
          row[0] is! int ||
          row[6] is! int) {
        throw const FormatException('Invalid Binance candle shape');
      }
      final open = row[0] as int;
      final close = row[6] as int;
      final prior = previous;
      if (open < 0 ||
          open >= boundary ||
          open % duration != 0 ||
          close != open + duration - 1 ||
          (prior != null && open - prior != duration)) {
        throw const FormatException('Non-contiguous or unclosed candles');
      }
      double parse(int index) {
        final raw = row[index];
        final value = raw is String ? double.tryParse(raw) : null;
        if (value == null || !value.isFinite || value < 0) {
          throw const FormatException('Invalid candle number');
        }
        return value;
      }

      bars.add(
        MarketBar(
          open,
          TradeCandle(
            parse(1),
            parse(2),
            parse(3),
            parse(4),
            sourceVolume: parse(5),
          ),
        ),
      );
      previous = open;
    }
    if (bars.last.timestamp != boundary - duration) {
      throw const FormatException('Latest closed candle missing');
    }
    validateBars(bars);
    return List.unmodifiable(bars);
  }
}
