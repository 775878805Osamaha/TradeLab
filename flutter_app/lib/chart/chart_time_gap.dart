import 'dart:math' as math;

import 'chart_viewport.dart';

/// Discontinuities are measured from supplied timestamps only. A closure,
/// a quiet feed or unavailable history can all produce the same gap.
class ChartTimeGap {
  const ChartTimeGap._();

  static int? nominalMs(String timeframe) => switch (timeframe) {
    '1m' => 60000, '2m' => 120000, '3m' => 180000, '4m' => 240000, '5m' => 300000, '10m' => 600000,
    '15m' => 900000, '30m' => 1800000, '1h' => 3600000, '4h' => 14400000, '12h' => 43200000,
    _ => null,
  };

  static List<({int index, double x, int elapsedMs})> visible({
    required List<int> timestamps, required ChartViewport viewport,
    required double width, required int candleCount, required String timeframe,
    required bool rangeMode,
  }) {
    final nominal = rangeMode ? null : nominalMs(timeframe);
    if (nominal == null || timestamps.length < candleCount) return const [];
    final (start, end) = viewport.visibleIndices(
      plotWidth: width, candleCount: candleCount, overdraw: 0);
    final marks = <({int index, double x, int elapsedMs})>[];
    // A marker is placed between two actual neighboring candles. A paused
    // Replay passes its revealed count, not the full source history.
    for (var i = math.max(1, start); i < end; i++) {
      final previous = timestamps[i - 1];
      if (previous <= 0) continue;
      final elapsed = timestamps[i] - previous;
      if (elapsed < nominal * 2) continue;
      final x = viewport.chartX(index: i, candleCount: candleCount,
        plotWidth: width) - viewport.barWidth / 2;
      if (x < 6 || x > width - 6) continue;
      final mark = (index: i, x: x, elapsedMs: elapsed);
      if (marks.isNotEmpty && x - marks.last.x < 28) {
        if (elapsed > marks.last.elapsedMs) marks[marks.length - 1] = mark;
      } else if (marks.length < 16) {
        marks.add(mark);
      } else {
        break;
      }
    }
    return marks;
  }
}
