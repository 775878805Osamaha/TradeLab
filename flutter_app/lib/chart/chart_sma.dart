import '../data/tradelab_data.dart';

/// A full-window simple moving average, independent of the visible viewport.
/// No values are emitted before warmup, or beyond the supplied Replay prefix.
class ChartSma {
  const ChartSma._();

  static double? at(List<TradeCandle> candles, int index, int length) {
    if (length <= 0 || index < length - 1 || index >= candles.length) {
      return null;
    }
    var sum = 0.0;
    for (var i = index - length + 1; i <= index; i++) {
      final close = candles[i].close;
      if (!close.isFinite) return null;
      sum += close;
    }
    final average = sum / length;
    return average.isFinite ? average : null;
  }
}

/// Compute once per immutable source and input, rather than summing a
/// potentially 500-bar window on every pointer movement.
class ChartSmaCache {
  List<TradeCandle>? _source;
  int? _length;
  List<double?>? _values;

  List<double?> valuesFor(List<TradeCandle> candles, int length) {
    if (!identical(candles, _source) || length != _length) {
      _source = candles;
      _length = length;
      final result = List<double?>.filled(candles.length, null);
      if (length >= 1 && length <= 500) {
        var sum = 0.0;
        var missing = 0;
        for (var i = 0; i < candles.length; i++) {
          final close = candles[i].close;
          if (close.isFinite) {
            sum += close;
          } else {
            missing++;
          }
          if (i >= length) {
            final old = candles[i - length].close;
            if (old.isFinite) {
              sum -= old;
            } else {
              missing--;
            }
          }
          if (i >= length - 1 && missing == 0 && sum.isFinite) {
            result[i] = sum / length;
          }
        }
      }
      _values = List.unmodifiable(result);
    }
    return _values!;
  }
}
