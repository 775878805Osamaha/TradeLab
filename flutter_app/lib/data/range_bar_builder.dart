import 'dart:math' as math;

import 'tradelab_data.dart';

/// Incremental price-distance bars for ordered BID ticks.
///
/// Decimal integer arithmetic avoids floating-point cancellation at exact
/// Forex/Gold boundaries. Each completed bar is tied to an incoming tick.
/// This is a TradeLab reference algorithm, not a claim of TradingView parity.
class RangeBarBuilder {
  RangeBarBuilder(
    this.priceDistance, {
    this.maxClosedBars = defaultMaxClosedBars,
  }) : _distance = _toUnits(priceDistance, 'priceDistance') {
    if (maxClosedBars < 1 || maxClosedBars > defaultMaxClosedBars) {
      throw ArgumentError.value(maxClosedBars, 'maxClosedBars');
    }
  }

  // cTrader metadata accepts up to ten decimal places. Keep scaled prices
  // within a safe integer range even when Flutter runs on the web.
  static const _scale = 10000000000;
  static const _maxExactUnits = 9007199254740991;
  static const defaultMaxClosedBars = 100000;

  final double priceDistance;
  final int maxClosedBars;
  final int _distance;
  final List<TradeCandle> _closed = [];
  double? _open;
  double? _high;
  double? _low;
  double? _lastPrice;
  int? _highestUnits;
  int? _lowestUnits;
  bool _closedOnLastQuote = false;

  static int _toUnits(double value, String field) {
    final scaled = value * _scale;
    if (!scaled.isFinite || scaled < 0.5 || scaled > _maxExactUnits) {
      throw ArgumentError.value(
          value, field, 'Outside supported decimal precision or magnitude');
    }
    return scaled.round();
  }

  List<TradeCandle> get closed => List.unmodifiable(_closed);

  int get closedCount => _closed.length;

  TradeCandle? get forming => _open == null || _closedOnLastQuote
      ? null
      : TradeCandle(_open!, _high!, _low!, _lastPrice!);

  void appendBidTick(double price) {
    final units = _toUnits(price, 'price');
    if (_open == null) {
      _open = _high = _low = _lastPrice = price;
      _highestUnits = _lowestUnits = units;
      return;
    }

    final highUnits = math.max(_highestUnits!, units);
    final lowUnits = math.min(_lowestUnits!, units);
    final completes = highUnits - lowUnits >= _distance;
    if (completes && _closed.length >= maxClosedBars) {
      throw const RangeBarCapacityException();
    }

    _lastPrice = price;
    _high = math.max(_high!, price);
    _low = math.min(_low!, price);
    _highestUnits = highUnits;
    _lowestUnits = lowUnits;
    _closedOnLastQuote = completes;
    if (completes) {
      // A quote jump is not a sequence of trades. Keep the observed OHLC,
      // even when the resulting bar is wider than the selected threshold.
      _closed.add(TradeCandle(_open!, _high!, _low!, price));
      _open = _high = _low = price;
      _highestUnits = _lowestUnits = units;
    }
  }

  List<TradeCandle> snapshot({bool includeForming = true}) => [
        ..._closed,
        if (includeForming && forming != null) forming!,
      ];
}

class RangeBarCapacityException implements Exception {
  const RangeBarCapacityException();
}
