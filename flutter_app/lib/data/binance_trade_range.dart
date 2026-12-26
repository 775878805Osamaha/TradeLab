import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'causal_market_event_tape.dart';
import 'fixed_tick_renko.dart';

typedef BinanceRangeTrade = ({
  int id,
  int utcMs,
  int priceUnits,
  String price,
  String quantity,
  bool buyerMaker,
});
typedef BinanceTradeRangeBar = ({
  int sourceOrdinal,
  int utcMs,
  int open,
  int high,
  int low,
  int close,
});

/// Immutable, display-only snapshot of a bounded Binance Spot recent-trades
/// window. A real trade, not inferred OHLC order, witnesses every bar close.
final class BinanceTradeRange {
  BinanceTradeRange._(
      this.symbol, this.tickUnits, this.cutoffUtcMs, this.trades, this.assets);

  static const limit = 1000;
  static const _scale = 100000000;
  static const _maximumUnits = 9007199254740991;
  static const _metadataBytes = 65536;
  static const _tradesBytes = 512000;

  final String symbol;
  final int tickUnits;

  /// Exact denominations from the verified exchangeInfo symbol; old
  /// injected snapshots can remain unlabelled rather than guessing units.
  final ({String base, String quote})? assets;
  final int cutoffUtcMs;
  final List<BinanceRangeTrade> trades;
  final _rangeProjections = Expando<bool>('Range source receipts');

  /// Exact ID from this one admitted contiguous snapshot. No history load or
  /// nearest-trade fallback; a matching ID across windows is not proof alone.
  int? ordinalOfTradeId(int id) {
    if (id < trades.first.id || id > trades.last.id) return null;
    final offset = id - trades.first.id;
    return trades[offset].id == id ? offset : null;
  }

  /// Exact raw witness in this admitted, contiguous trade snapshot.
  /// The offset can change between rolling responses, even at the same UTC.
  int? ordinalOfExactTrade(
      {required int id, required int utcMs, required int priceUnits}) {
    final offset = ordinalOfTradeId(id);
    if (offset == null) return null;
    final row = trades[offset];
    return row.utcMs == utcMs && row.priceUnits == priceUnits
        ? offset
        : null;
  }

  static int _decimalUnits(Object? raw) {
    if (raw is! String ||
        raw.length > 24 ||
        !RegExp(r'^\d{1,8}(\.\d{1,8})?$').hasMatch(raw)) {
      throw const FormatException('Unverified decimal price');
    }
    final fields = raw.split('.');
    final units = int.parse(fields[0]) * _scale +
        (fields.length == 2 ? int.parse(fields[1].padRight(8, '0')) : 0);
    if (units <= 0 || units > _maximumUnits) {
      throw const FormatException('Price outside exact grid');
    }
    return units;
  }

  /// No synthetic price is constructed; boundaries are measured using the
  /// server's exact PRICE_FILTER tick size. A price jump closes one observed
  /// bar at the actual trade. No phantom bars or guessed intermediate fills.
  ///
  /// TradingView documents tick-based range thresholds and optional phantom
  /// bars: https://www.tradingview.com/support/solutions/43000474007-understanding-range-charts/
  /// This observed-print grouping is an explicit TradeLab convention.
  CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar> project(
      int rangeTicks,
      {int? revealedSourceCount}) {
    if (rangeTicks < 1 ||
        rangeTicks > 100000 ||
        rangeTicks > _maximumUnits ~/ tickUnits) {
      throw RangeError.value(rangeTicks, 'rangeTicks');
    }
    final revealed = revealedSourceCount ?? trades.length;
    RangeError.checkValueInInterval(revealed, 0, trades.length);
    final distance = rangeTicks * tickUnits;
    int? open;
    var high = 0, low = 0;
    final bars = <BinanceTradeRangeBar>[];
    for (var i = 0; i < revealed; i++) {
      final trade = trades[i];
      final price = trade.priceUnits;
      final start = open;
      if (start == null) {
        open = high = low = price;
        continue;
      }
      high = math.max(high, price);
      low = math.min(low, price);
      if (high - low < distance) continue;
      bars.add((
        sourceOrdinal: i,
        utcMs: trade.utcMs,
        open: start,
        high: high,
        low: low,
        close: price
      ));
      open = high = low = price;
    }
    final tape = CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar>(
      source: trades.take(revealed),
      events: bars,
      timestampOfSource: (trade) => trade.utcMs,
      sourceOrdinalOf: (bar) => bar.sourceOrdinal,
      sourceUtcOf: (bar) => bar.utcMs,
    );
    _rangeProjections[tape] = true;
    return tape;
  }

  /// Exact ordered original prints forming this observed Range Bar.
  /// The prior bar's closing trade also seeds the next bar, so adjacent
  /// receipts share one boundary trade. These lists are not volume buckets.
  List<BinanceRangeTrade> rangeBarTrades(
    CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar> tape,
    MarketEventAddress address, {
    required int revealedSourceCount,
  }) {
    final hit = _rangeProjections[tape] == true
        ? tape.resolve(address, revealedSourceCount: revealedSourceCount)
        : null;
    if (hit == null) throw const FormatException('Range bar is not witnessed');
    final index = hit.eventIndex;
    final first = index == 0 ? 0 : tape.events[index - 1].sourceOrdinal;
    final last = address.sourceOrdinal;
    if (first >= last || last >= revealedSourceCount) {
      throw const FormatException('Invalid Range bar source bounds');
    }
    return List.unmodifiable(tape.source.getRange(first, last + 1));
  }

  static const maxPreviewRenkoBricks = 4096;

  /// Fixed boxes seeded at the first admitted trade, not a zero-origin grid.
  /// One box continues a trend and two boxes reverse it. All boxes crossed by
  /// a jump share exactly one original trade witness, never invented ticks.
  /// See https://www.tradingview.com/support/solutions/43000481040-what-do-renko-wicks-mean/
  /// No wick, ATR, projected or time-interval candle prices are inferred.
  CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar> projectRenko(
    int boxTicks, {
    int? revealedSourceCount,
  }) {
    if (boxTicks < 1 ||
        boxTicks > 100000 ||
        boxTicks > _maximumUnits ~/ tickUnits) {
      throw RangeError.value(boxTicks, 'boxTicks');
    }
    final revealed = revealedSourceCount ?? trades.length;
    RangeError.checkValueInInterval(revealed, 0, trades.length);
    final projector =
        FixedTickRenko(boxTicks: boxTicks, maxBricks: maxPreviewRenkoBricks);
    final bars = <BinanceTradeRangeBar>[];
    for (var i = 0; i < revealed; i++) {
      final raw = trades[i];
      final crossing = projector.ingest(
          utcMs: raw.utcMs, priceTicks: raw.priceUnits ~/ tickUnits);
      for (final brick in crossing) {
        final open = brick.openTicks * tickUnits;
        final close = brick.closeTicks * tickUnits;
        bars.add((
          sourceOrdinal: brick.sourceOrdinal,
          utcMs: brick.sourceUtcMs,
          open: open,
          high: math.max(open, close),
          low: math.min(open, close),
          close: close
        ));
      }
    }
    return CausalMarketEventTape<BinanceRangeTrade, BinanceTradeRangeBar>(
      source: trades.take(revealed),
      events: bars,
      timestampOfSource: (trade) => trade.utcMs,
      sourceOrdinalOf: (bar) => bar.sourceOrdinal,
      sourceUtcOf: (bar) => bar.utcMs,
    );
  }

  String formatPrice(int units) {
    final whole = units ~/ _scale;
    final fraction = (units % _scale)
        .toString()
        .padLeft(8, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$whole' : '$whole.$fraction';
  }

  factory BinanceTradeRange.admit({
    required String symbol,
    required Object? exchangeInfo,
    required Object? individualTrades,
    required int cutoffUtcMs,
  }) {
    if (!RegExp(r'^[A-Z0-9]{2,20}$').hasMatch(symbol) ||
        cutoffUtcMs <= 0 ||
        cutoffUtcMs > CausalMarketEventTape.maxUtcMs) {
      throw const FormatException('Invalid trade snapshot request');
    }
    if (exchangeInfo is! Map ||
        exchangeInfo['symbols'] is! List ||
        (exchangeInfo['symbols'] as List).length != 1) {
      throw const FormatException('Unverified market symbol metadata');
    }
    final market = (exchangeInfo['symbols'] as List).single;
    if (market is! Map ||
        market['symbol'] != symbol ||
        market['status'] != 'TRADING' ||
        market['isSpotTradingAllowed'] != true ||
        market['filters'] is! List) {
      throw const FormatException('Unverified Spot market');
    }
    final baseAsset = market['baseAsset'];
    final quoteAsset = market['quoteAsset'];
    ({String base, String quote})? assets;
    if (market.containsKey('baseAsset') || market.containsKey('quoteAsset')) {
      final assetCode = RegExp(r'^[A-Z0-9]{1,20}$');
      if (baseAsset is! String ||
          quoteAsset is! String ||
          !assetCode.hasMatch(baseAsset) ||
          !assetCode.hasMatch(quoteAsset) ||
          baseAsset == quoteAsset ||
          '$baseAsset$quoteAsset' != symbol) {
        throw const FormatException('Invalid Spot base/quote denomination');
      }
      assets = (base: baseAsset, quote: quoteAsset);
    }
    final filters = (market['filters'] as List)
        .where((e) => e is Map && e['filterType'] == 'PRICE_FILTER');
    if (filters.length != 1) throw const FormatException('Ambiguous tick size');
    final tickUnits = _decimalUnits((filters.single as Map)['tickSize']);
    if (individualTrades is! List ||
        individualTrades.isEmpty ||
        individualTrades.length > limit) {
      throw const FormatException('Invalid recent-trade window');
    }
    int? previousId;
    var previousTime = -1;
    final trades = <BinanceRangeTrade>[];
    for (final trade in individualTrades) {
      if (trade is! Map ||
          trade['id'] is! int ||
          trade['time'] is! int ||
          trade['isBuyerMaker'] is! bool ||
          trade['qty'] is! String ||
          !_positiveQuantity(trade['qty'] as String)) {
        throw const FormatException('Malformed individual Spot trade');
      }
      final id = trade['id'] as int;
      final utcMs = trade['time'] as int;
      final priceUnits = _decimalUnits(trade['price']);
      if (id < 0 ||
          id > _maximumUnits ||
          utcMs <= 0 ||
          utcMs > CausalMarketEventTape.maxUtcMs ||
          utcMs < previousTime ||
          priceUnits % tickUnits != 0 ||
          (previousId != null && id != previousId + 1)) {
        throw const FormatException(
            'Trade gap, invalid timestamp or tick grid');
      }
      previousId = id;
      previousTime = utcMs;
      if (utcMs <= cutoffUtcMs) {
        trades.add((
          id: id,
          utcMs: utcMs,
          priceUnits: priceUnits,
          price: trade['price'] as String,
          quantity: trade['qty'] as String,
          buyerMaker: trade['isBuyerMaker'] as bool,
        ));
      }
    }
    if (trades.isEmpty)
      throw const FormatException('No trades at snapshot cutoff');
    return BinanceTradeRange._(
        symbol, tickUnits, cutoffUtcMs, List.unmodifiable(trades), assets);
  }

  static bool _positiveQuantity(String raw) =>
      raw.length <= 24 &&
      RegExp(r'^\d+(\.\d+)?$').hasMatch(raw) &&
      RegExp(r'[1-9]').hasMatch(raw);

  /// Two public market-data GETs only. No keys, no orders and no fallback
  /// providers. The clock is captured when the recent-trades response finishes.
  ///
  /// https://developers.binance.com/en/docs/products/spot/rest-api/market-data-endpoints
  static Future<BinanceTradeRange> load(
    String symbol, {
    http.Client? client,
    DateTime Function()? clock,
    bool Function()? current,
    Future<void>? abort,
  }) async {
    if (!RegExp(r'^[A-Z0-9]{2,20}$').hasMatch(symbol)) {
      throw const FormatException('Invalid Spot symbol');
    }
    final owned = client ?? http.Client();
    void ensureCurrent() {
      if (current?.call() == false)
        throw const FormatException('Range request retired');
    }

    Future<Object?> get(String path, Map<String, String> query, int cap) async {
      ensureCurrent();
      final request = http.AbortableRequest(
          'GET', Uri.https('api.binance.com', path, query),
          abortTrigger: abort)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final response =
          await owned.send(request).timeout(const Duration(seconds: 15));
      ensureCurrent();
      if (response.statusCode != 200 || (response.contentLength ?? 0) > cap) {
        throw const FormatException('Binance market data unavailable');
      }
      final bytes = <int>[];
      await for (final fragment
          in response.stream.timeout(const Duration(seconds: 8))) {
        ensureCurrent();
        if (bytes.length + fragment.length > cap) {
          throw const FormatException('Exceeded Binance response limit');
        }
        bytes.addAll(fragment);
      }
      return jsonDecode(utf8.decode(bytes));
    }

    try {
      final exchange =
          await get('/api/v3/exchangeInfo', {'symbol': symbol}, _metadataBytes)
              .timeout(const Duration(seconds: 20));
      final recent = await get('/api/v3/trades',
              {'symbol': symbol, 'limit': '$limit'}, _tradesBytes)
          .timeout(const Duration(seconds: 20));
      final cutoff = (clock ?? DateTime.now)().millisecondsSinceEpoch;
      ensureCurrent();
      return BinanceTradeRange.admit(
          symbol: symbol,
          exchangeInfo: exchange,
          individualTrades: recent,
          cutoffUtcMs: cutoff);
    } finally {
      if (client == null) owned.close();
    }
  }
}
