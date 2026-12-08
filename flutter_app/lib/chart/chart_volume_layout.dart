import 'dart:math' as math;

import '../data/tradelab_data.dart';
import 'chart_viewport.dart';

typedef ChartVolumeColumn = ({int index, double x, double fraction, bool rising});

/// The chart's existing x scale is authoritative. Use the full number of
/// *displayed* candles for geometry so the bars stay aligned when Replay
/// temporarily shows a forming candle. Never read volume past closed history.
abstract final class ChartVolumeLayout {
  static List<ChartVolumeColumn> visible({
    required List<TradeCandle> sourceCandles,
    required ChartViewport viewport,
    required int displayedCount,
    required int closedCount,
    required double plotWidth,
  }) {
    if (displayedCount <= 0 || closedCount <= 0 || !plotWidth.isFinite ||
        plotWidth <= 0) return const [];
    final limit = math.min(closedCount, math.min(sourceCandles.length, displayedCount));
    final (first, last) = viewport.visibleIndices(
      plotWidth: plotWidth, candleCount: displayedCount, overdraw: 0);
    final available = <({int index,double x,double value,bool rising})>[];
    var maximum = 0.0;
    for (var index = math.max(0, first); index < math.min(last, limit); index++) {
      final bar = sourceCandles[index];
      final value = bar.sourceVolume;
      if (value == null || !value.isFinite || value < 0) continue;
      final x = viewport.chartX(index: index, candleCount: displayedCount,
        plotWidth: plotWidth);
      if (!x.isFinite || x < 0 || x > plotWidth) continue;
      maximum = math.max(maximum, value);
      available.add((index: index, x: x, value: value, rising: bar.positive));
    }
    return [
      for (final item in available)
        (index:item.index, x:item.x, fraction:maximum > 0 ? item.value / maximum : 0.0,
          rising:item.rising),
    ];
  }
}
