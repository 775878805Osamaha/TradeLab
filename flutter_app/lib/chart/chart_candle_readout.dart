import '../data/tradelab_data.dart';
import 'chart_viewport.dart';

class ChartCandleReadout {
  const ChartCandleReadout(this.index, this.candle, this.change, this.percent);
  final int index;
  final TradeCandle candle;
  final double? change, percent;

  /// Without a crosshair, describe the rightmost candle in the visible pane.
  /// A crosshair on blank space still means no candle. Never label the pane
  /// with an offscreen quote merely because it is the newest source bar.
  static ChartCandleReadout? resolve(List<TradeCandle> candles,
      ChartViewport viewport, double plotWidth, {double? touchX}) {
    if (candles.isEmpty) return null;
    final index = touchX == null ? _lastOnScreen(candles.length, viewport, plotWidth) :
        ChartCrosshairSnap.resolve(viewport: viewport, touchX: touchX,
          plotWidth: plotWidth, candleCount: candles.length).index;
    if (index == null) return null;
    final candle = candles[index];
    final previous = index > 0 ? candles[index - 1].close : null;
    final delta = previous != null && previous.isFinite && candle.close.isFinite
      ? candle.close - previous : null;
    final change = delta!=null&&delta.isFinite?delta:null;
    final ratio = change != null && previous != null && previous != 0
      ? change / previous * 100 : null;
    final percent=ratio!=null&&ratio.isFinite?ratio:null;
    return ChartCandleReadout(index, candle, change, percent);
  }

  static int? _lastOnScreen(int count, ChartViewport viewport, double width) {
    final (from, to) = viewport.visibleIndices(
      plotWidth: width, candleCount: count, overdraw: 0,
    );
    for (var index = to - 1; index >= from; index--) {
      final x = viewport.chartX(index: index, candleCount: count, plotWidth: width);
      if (x >= 0 && x < width) return index;
    }
    return null;
  }
}
