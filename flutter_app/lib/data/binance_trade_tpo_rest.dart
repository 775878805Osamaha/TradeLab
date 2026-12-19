import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'binance_trade_tpo.dart';

final class BinanceTpoRestReceipt {
  const BinanceTpoRestReceipt._(this.symbol, this.window, this.profile,
      this.requests, this.responseBytes, this.elapsed);
  final String symbol;
  final BinanceTpoQualifiedWindow window;
  final BinanceTradeTpo profile;
  final int requests, responseBytes;
  final Duration elapsed;
}

final class BinanceTpoRestRetired implements Exception {
  const BinanceTpoRestRetired();
}

/// Bounded, read-only candidate for the public Binance Spot aggTrades API.
/// Used only by the read-only ETHUSDT Preview pilot; no account session.
///
/// A bounded time probe before the opening boundary establishes a genuine
/// predecessor. All subsequent pages use only inclusive fromId + limit.
/// Both aggregate and underlying IDs are checked across seams. An exhausted
/// budget, timeout, unavailable market or missing witness never returns data.
/// https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market
abstract final class BinanceTpoRest {
  static const maxRequests = 64;
  static const maxResponseBytes = 8 * 1024 * 1024;
  static const _pageBytes = 256 * 1024;
  static const _concurrency = 4;
  static const _metadataBytes = 64 * 1024;
  static const deadline = Duration(seconds: 90);
  static const _requestTimeout = Duration(seconds: 12);
  static const _idleTimeout = Duration(seconds: 5);

  static Future<BinanceTpoRestReceipt> load({
    required String symbol,
    required int startUtcMs,
    required int endUtcMs,
    required int blockMinutes,
    required int rowTicks,
    http.Client? client,
    DateTime Function()? clock,
    bool Function()? current,
    Future<void>? abort,
    int requestBudget = maxRequests,
    Duration timeout = deadline,
  }) async {
    if (!RegExp(r'^[A-Z0-9]{2,20}$').hasMatch(symbol) ||
        startUtcMs <= 0 ||
        rowTicks < 1 ||
        rowTicks > BinanceTpoSpotAdmission.maxExact) {
      throw const FormatException('Invalid public TPO symbol or grid');
    }
    RangeError.checkValueInInterval(requestBudget, 4, maxRequests);
    if (timeout <= Duration.zero || timeout > deadline) {
      throw ArgumentError.value(timeout, 'timeout');
    }
    BinanceTradeTpo.validateSchedule(
        startUtcMs: startUtcMs, endUtcMs: endUtcMs, blockMinutes: blockMinutes);
    final admittedAt = (clock ?? DateTime.now)().millisecondsSinceEpoch;
    if (endUtcMs > admittedAt)
      throw const FormatException('TPO window is still open');

    final owned = client ?? http.Client();
    final watch = Stopwatch()..start();
    final retired = Completer<void>();
    Object? stopReason;
    var requestCount = 0, responseBytes = 0;
    void stop(Object error) {
      if (!retired.isCompleted) {
        stopReason = error;
        retired.complete();
      }
    }

    final timer =
        Timer(timeout, () => stop(TimeoutException('TPO admission deadline')));
    abort?.then<void>((_) => stop(const BinanceTpoRestRetired()),
        onError: (Object _) => stop(const BinanceTpoRestRetired()));

    void ensureCurrent() {
      if (watch.elapsed >= timeout)
        stop(TimeoutException('TPO admission deadline'));
      if (current?.call() == false) stop(const BinanceTpoRestRetired());
      final reason = stopReason;
      if (reason != null) throw reason;
    }

    Future<Object?> get(String path, Map<String, String> query, int cap) async {
      ensureCurrent();
      if (++requestCount > requestBudget || responseBytes >= maxResponseBytes) {
        throw const FormatException(
            'TPO REST budget exhausted before both witnesses');
      }
      final request = http.AbortableRequest(
        'GET',
        Uri.https('api.binance.com', path, query),
        abortTrigger: retired.future,
      )
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final response = await owned.send(request).timeout(_requestTimeout);
      ensureCurrent();
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > cap ||
          (response.contentLength ?? 0) > maxResponseBytes - responseBytes) {
        // Rate limits, redirects and HTTP errors are terminal; never retry.
        throw const FormatException(
            'Binance TPO response unavailable or over budget');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(_idleTimeout)) {
        ensureCurrent();
        if (chunk.length > cap - bytes.length ||
            chunk.length > maxResponseBytes - responseBytes) {
          throw const FormatException('Binance TPO byte budget exhausted');
        }
        responseBytes += chunk.length;
        bytes.add(chunk);
      }
      ensureCurrent();
      return jsonDecode(utf8.decode(bytes.takeBytes()));
    }

    Future<BinanceTpoRestReceipt> run() async {
      // An already completed explicit cancellation must win before dispatch.
      if (abort != null) await Future<void>.value();
      ensureCurrent();
      final exchange =
          await get('/api/v3/exchangeInfo', {'symbol': symbol}, _metadataBytes);
      final tick = BinanceTpoSpotAdmission.spotTickUnits(symbol, exchange);
      if (rowTicks > BinanceTpoSpotAdmission.maxExact ~/ tick) {
        throw const FormatException('TPO row exceeds exact price grid');
      }
      final admission = BinanceTpoWindowAdmission(
          tickUnits: tick,
          startUtcMs: startUtcMs,
          endUtcMs: endUtcMs,
          admittedAtUtcMs: admittedAt);
      // Inclusive endTime establishes a strictly earlier left witness;
      // bigger probes happen only when Binance returns no trades at all.
      for (final lookback in [1000, 10000, 60000]) {
        final before = math.max(0, startUtcMs - lookback);
        final page = await get(
            '/api/v3/aggTrades',
            {
              'symbol': symbol,
              'startTime': '$before',
              'endTime': '${startUtcMs - 1}',
              'limit': '${BinanceTpoSpotAdmission.maxPageRows}',
            },
            _pageBytes);
        if (page is! List)
          throw const FormatException('Malformed Binance trade page');
        if (page.isEmpty) continue;
        admission.appendPage(page,
            minimumUtcMs: before, maximumUtcMs: startUtcMs - 1);
        break;
      }
      if (admission.nextAggregateId == null) {
        throw const FormatException('Missing bounded left witness');
      }
      // Obtain the earliest admitted right witness separately. Knowing both
      // exact ID anchors bounds requests before any history pages are issued.
      BinanceTpoPrint? right;
      for (final lookahead in [1000, 10000, 60000]) {
        final until = math.min(admittedAt, endUtcMs + lookahead - 1);
        final page = await get(
            '/api/v3/aggTrades',
            {
              'symbol': symbol,
              'startTime': '$endUtcMs',
              'endTime': '$until',
              'limit': '1',
            },
            _pageBytes);
        if (page is! List || page.length > 1) {
          throw const FormatException('Malformed right-witness response');
        }
        if (page.isEmpty) continue;
        final observed = BinanceTpoSpotAdmission.parsePrint(page.single, tick);
        if (observed.utcMs < endUtcMs || observed.utcMs > until) {
          throw const FormatException(
              'Right witness is outside its requested clock');
        }
        right = observed;
        break;
      }
      if (right == null)
        throw const FormatException('Missing bounded right witness');
      final anchor = right;
      final left = admission.lastWitness!;
      final first = admission.nextAggregateId!;
      final needed = anchor.aggregateId - first + 1;
      if (needed < 1 ||
          anchor.firstTradeId <= left.lastTradeId ||
          anchor.lastTradeId - left.firstTradeId >=
              BinanceTpoSpotAdmission.maxSourceRows ||
          needed >= BinanceTpoSpotAdmission.maxSourceRows) {
        throw const FormatException(
            'Witnessed TPO request exceeds its trade bound');
      }
      const size = BinanceTpoSpotAdmission.maxPageRows;
      final pages = (needed + size - 1) ~/ size;
      if (pages > requestBudget - requestCount) {
        throw const FormatException(
            'TPO REST request budget exhausted before paging');
      }

      Future<(int, List)> fetch(int pageIndex) async {
        final cursor = first + pageIndex * size;
        final limit = math.min(size, anchor.aggregateId - cursor + 1);
        final page = await get(
            '/api/v3/aggTrades',
            {
              'symbol': symbol,
              'fromId': '$cursor',
              'limit': '$limit',
            },
            _pageBytes);
        if (page is! List || page.length != limit) {
          throw const FormatException('Missing exact contiguous Binance page');
        }
        return (cursor, page);
      }

      for (var i = 0; i < pages; i += _concurrency) {
        ensureCurrent();
        // Ordered validation of bounded in-flight pages. No partial publication
        // or use of later pages after an earlier gap/error.
        final batch = await Future.wait([
          for (var j = i; j < math.min(i + _concurrency, pages); j++) fetch(j),
        ], eagerError: true);
        for (final (cursor, page) in batch) {
          ensureCurrent();
          admission.appendPage(page, expectedFromId: cursor);
        }
      }
      ensureCurrent();
      final window = admission.finish();
      if (window.source.last != anchor) {
        throw const FormatException(
            'Paged right witness changed during admission');
      }
      final profile = BinanceTradeTpo.fromQualifiedWindow(window,
          blockMinutes: blockMinutes, rowTicks: rowTicks);
      ensureCurrent();
      return BinanceTpoRestReceipt._(
          symbol, window, profile, requestCount, responseBytes, watch.elapsed);
    }

    try {
      return await Future.any<BinanceTpoRestReceipt>([
        retired.future.then<BinanceTpoRestReceipt>((_) => throw stopReason!),
        run(),
      ]);
    } finally {
      timer.cancel();
      // Abort late responses even when an injected client remains open.
      stop(const BinanceTpoRestRetired());
      if (client == null) owned.close();
    }
  }
}
