import 'dart:math' as math;
import '../data/tradelab_data.dart';

/// Population standard deviation (Pine ta.stdev's default biased mode).
/// All values derive from the supplied source prefix only.
class ChartBollingerValues {
  ChartBollingerValues(List<double?> basis, List<double?> upper, List<double?> lower)
    : basis = List.unmodifiable(basis), upper = List.unmodifiable(upper),
      lower = List.unmodifiable(lower);
  final List<double?> basis, upper, lower;
  List<List<double?>> get lines => [basis, upper, lower];
}

abstract final class ChartBollinger {
  static ChartBollingerValues calculate(List<TradeCandle> candles,
      {int length = 20, double factor = 2}) {
    if (length < 2 || length > 500 || !factor.isFinite ||
        factor <= 0 || factor > 100) throw ArgumentError('Invalid Bollinger inputs');
    final basis = List<double?>.filled(candles.length, null);
    final upper = List<double?>.filled(candles.length, null);
    final lower = List<double?>.filled(candles.length, null);
    // Two-pass centered variance avoids cancellation at large price offsets
    // and tiny tick sizes. Cached per source, not evaluated during pan.
    for (var i = length - 1; i < candles.length; i++) {
      final first = i - length + 1;
      final origin = candles[first].close;
      var sum = 0.0;
      var valid = origin.isFinite;
      for (var j = first; j <= i && valid; j++) {
        final value = candles[j].close;
        valid = value.isFinite;
        sum += value - origin;
      }
      if (!valid || !sum.isFinite) continue;
      final mean = sum / length;
      var squares = 0.0;
      for (var j = first; j <= i; j++) {
        final delta = candles[j].close - origin - mean;
        squares += delta * delta;
      }
      final middle = origin + mean;
      final sd = factor * math.sqrt(squares / length);
      if (!middle.isFinite || !sd.isFinite) continue;
      basis[i] = middle;
      upper[i] = middle + sd;
      lower[i] = middle - sd;
    }
    return ChartBollingerValues(basis, upper, lower);
  }
}

class ChartBollingerCache {
  List<TradeCandle>? _source;
  int? _length;
  double? _factor;
  ChartBollingerValues? _values;

  ChartBollingerValues valuesFor(List<TradeCandle> candles, int length, double factor) {
    if (!identical(candles, _source) || _length != length || _factor != factor) {
      final result = ChartBollinger.calculate(candles, length: length, factor: factor);
      _source = candles;
      _length = length;
      _factor = factor;
      _values = result;
    }
    return _values!;
  }
}
