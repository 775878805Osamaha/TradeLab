import '../data/tradelab_data.dart';

/// Native chart EMA, using the first close as seed and alpha=2/(n+1).
/// Identical to the tested standalone EMA on the advanced chart branch.
/// Only the provided candle prefix is read, never a hidden Replay suffix.
class ChartEma {
  const ChartEma._();

  static List<double?> calculate(List<TradeCandle> candles, int length) {
    if (length < 1 || length > 500) {
      return List<double?>.unmodifiable(
          List<double?>.filled(candles.length, null));
    }
    final alpha = 2.0 / (length + 1);
    final output = <double?>[];
    double? previous;
    for (final candle in candles) {
      final close = candle.close;
      if (!close.isFinite) {
        output.add(null);
        continue;
      }
      previous = previous == null
          ? close : alpha * close + (1 - alpha) * previous;
      output.add(previous);
    }
    return List<double?>.unmodifiable(output);
  }
}

/// ChartScreen replaces its source snapshots rather than mutating them.
/// Keep one immutable output per source identity and period, so pan/zoom
/// never recomputes the full EMA. Replay uses a stable read-only prefix.
class ChartEmaCache {
  List<TradeCandle>? _source;
  int? _length;
  List<double?>? _values;

  List<double?> valuesFor(List<TradeCandle> candles, int length) {
    if (!identical(_source, candles) || _length != length) {
      _source = candles;
      _length = length;
      _values = ChartEma.calculate(candles, length);
    }
    return _values!;
  }
}
