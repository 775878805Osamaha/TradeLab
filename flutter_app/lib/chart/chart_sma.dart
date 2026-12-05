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
