import '../data/tradelab_data.dart';
import 'chart_viewport.dart';

class ChartCandleReadout {
  const ChartCandleReadout(this.index, this.candle, this.change, this.percent);
  final int index;
  final TradeCandle candle;
  final double? change, percent;

  /// No crosshair means the latest supplied candle. A crosshair on blank
  /// space means no candle, not an unrelated quote or a future Replay bar.
  static ChartCandleReadout? resolve(List<TradeCandle> candles,
      ChartViewport viewport, double plotWidth, {double? touchX}) {
    if (candles.isEmpty) return null;
    final index = touchX == null ? candles.length - 1 :
        ChartCrosshairSnap.resolve(viewport: viewport, touchX: touchX,
          plotWidth: plotWidth, candleCount: candles.length).index;
    if (index == null) return null;
    final candle = candles[index];
    final previous = index > 0 ? candles[index - 1].close : null;
    final change = previous != null && previous.isFinite
      ? candle.close - previous : null;
    final percent = change != null && previous != null && previous != 0
      ? change / previous * 100 : null;
    return ChartCandleReadout(index, candle, change, percent);
  }
}
