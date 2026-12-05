import 'dart:math' as math;

import '../data/tradelab_data.dart';
import 'chart_value_prefix.dart';

class ChartSupertrendValues {
  ChartSupertrendValues(List<double?> up, List<double?> down)
      : up = List<double?>.unmodifiable(up),
        down = List<double?>.unmodifiable(down);

  ChartSupertrendValues._prefix(ChartSupertrendValues source, int count)
      : up = ChartValuePrefix(source.up, count),
        down = ChartValuePrefix(source.down, count);
  ChartSupertrendValues prefix(int count) => ChartSupertrendValues._prefix(this, count);

  final List<double?> up;
  final List<double?> down;
}

/// Native Supertrend, factor 3 / ATR 10, using the same band recurrence
/// as the V2-reference-tested advanced branch. The warmup sentinel is not
/// a price; the two trend segments deliberately break at reversals.
class ChartSupertrend {
  const ChartSupertrend._();

  static ChartSupertrendValues calculate(List<TradeCandle> candles,
      {int length = 10, double factor = 3.0}) {
    if (length < 1 || length > 500 || !factor.isFinite ||
        factor <= 0 || factor > 100) {
      throw ArgumentError('Invalid Supertrend settings');
    }
    final up = List<double?>.filled(candles.length, null);
    final down = List<double?>.filled(candles.length, null);
    var samples = 0;
    var trSum = 0.0;
    double? atr, previousClose, upperBand, lowerBand, trend;
    for (var i = 0; i < candles.length; i++) {
      final bar = candles[i];
      final prevClose = previousClose;
      final previousAtr = atr;
      final tr = prevClose == null ? bar.high - bar.low :
        math.max(bar.high - bar.low, math.max(
          (bar.high - prevClose).abs(), (bar.low - prevClose).abs()));
      if (atr == null) {
        trSum += tr;
        samples++;
        if (samples == length) atr = trSum / length;
      } else {
        atr = (tr + (length - 1) * atr) / length;
      }
      final mid = (bar.high + bar.low) / 2;
      final upper = atr == null ? null : mid + factor * atr;
      final lower = atr == null ? null : mid - factor * atr;
      final prevUpper = upperBand ?? 0.0;
      final prevLower = lowerBand ?? 0.0;
      upperBand = ((upper != null && upper < prevUpper) ||
          (prevClose != null && prevClose > prevUpper)) ? upper : prevUpper;
      lowerBand = ((lower != null && lower > prevLower) ||
          (prevClose != null && prevClose < prevLower)) ? lower : prevLower;
      final int direction;
      if (previousAtr == null) {
        direction = 1;
      } else if (trend != null && trend == prevUpper) {
        direction = upperBand != null && bar.close > upperBand ? -1 : 1;
      } else {
        direction = lowerBand != null && bar.close < lowerBand ? 1 : -1;
      }
      trend = direction == -1 ? lowerBand : upperBand;
      previousClose = bar.close;
      if (i < length - 1 || trend == null) continue;
      if (direction == -1) {
        up[i] = trend;
      } else {
        down[i] = trend;
      }
    }
    return ChartSupertrendValues(up, down);
  }
}

/// Cache one source identity. Replay passes a stable, read-only prefix.
class ChartSupertrendCache {
  List<TradeCandle>? _source;
  ChartSupertrendValues? _result;
  int? _length;
  double? _factor;

  ChartSupertrendValues valuesFor(List<TradeCandle> candles,
      {int length = 10, double factor = 3.0}) {
    if (!identical(candles, _source) || _length != length || _factor != factor) {
      final result = ChartSupertrend.calculate(candles, length: length, factor: factor);
      _source = candles;
      _length = length;
      _factor = factor;
      _result = result;
    }
    return _result!;
  }
}
