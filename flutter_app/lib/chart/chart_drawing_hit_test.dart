import 'dart:math' as math;
import 'dart:ui';

import 'chart_annotations.dart';
import 'chart_line_geometry.dart';

/// Paint-consistent hit testing for real source-anchored chart drawings.
///
/// Do not perform expensive price-axis transforms for historical finite
/// drawings which the painter already proved cannot intersect the plot.
/// Rays, extended lines, crosslines, Fibonacci levels and parallel channels
/// remain eligible even if their source anchors are far offscreen.
///
/// Works only with the caller's revealed Replay-prefix source indices;
/// does not request candles, generate timestamps or read future prices.
class ChartDrawingHitTest {
  const ChartDrawingHitTest._();

  /// Select the nearest actually visible handle, even when multiple touch
  /// targets overlap at deep zoom. The visible radius is deliberately
  /// smaller than the accessible touch radius. Clipped invisible handles
  /// cannot steal a swipe or tap from the chart.
  static T? nearestVisibleHandle<T>({
    required Offset point,
    required Iterable<(T, Offset)> handles,
    required double plotWidth,
    required double plotHeight,
    required double touchRadius,
    required double paintedRadius,
  }) {
    if (!point.dx.isFinite || !point.dy.isFinite ||
        !plotWidth.isFinite || !plotHeight.isFinite ||
        plotWidth <= 0 || plotHeight <= 0 ||
        !touchRadius.isFinite || touchRadius < 0 ||
        !paintedRadius.isFinite || paintedRadius < 0 ||
        point.dx < 0 || point.dx >= plotWidth ||
        point.dy < 0 || point.dy >= plotHeight) return null;
    T? nearest;
    var best = touchRadius * touchRadius;
    for (final (handle, center) in handles) {
      if (!center.dx.isFinite || !center.dy.isFinite ||
          center.dx < -paintedRadius ||
          center.dx > plotWidth + paintedRadius ||
          center.dy < -paintedRadius ||
          center.dy > plotHeight + paintedRadius) continue;
      final distance = (center - point).distanceSquared;
      if (distance <= best && (nearest == null || distance < best)) {
        nearest = handle;
        best = distance;
      }
    }
    return nearest;
  }

  static int? hit({
    required Offset position,
    required List<ChartPattern> patterns,
    required int revealedCount,
    required double plotWidth,
    required double plotHeight,
    required double Function(int sourceIndex) sourceX,
    required double Function(double marketPrice) sourceY,
    int? selectedPatternIndex,
    int? visibleStartIndex,
    int? visibleEndIndex,
    double touchRadius = 17,
  }) {
    // A touch on the ruler, bottom time axis or invalid pointer centroid
    // must not read/choose any source drawing.
    if (revealedCount <= 0 ||
        !position.dx.isFinite || !position.dy.isFinite ||
        !plotWidth.isFinite || plotWidth <= 0 ||
        !plotHeight.isFinite || plotHeight <= 0 ||
        !touchRadius.isFinite || touchRadius < 0 ||
        position.dx < 0 || position.dx >= plotWidth ||
        position.dy < 0 || position.dy >= plotHeight) {
      return null;
    }

    final plot = Rect.fromLTWH(0, 0, plotWidth, plotHeight);
    // Reverse order: most recently created/visually topmost drawing wins.
    for (var i = patterns.length - 1; i >= 0; i--) {
      final pattern = patterns[i];
      if (!pattern.visibleAt(revealedCount)) continue;
      // Most annotations are finite and far outside the current 100k+
      // history window. Skip both chartX calls before expensive geometry.
      // Optional for pure tests with custom (non-viewport) sourceX functions.
      if (i != selectedPatternIndex &&
          visibleStartIndex != null && visibleEndIndex != null &&
          ChartLineGeometry.definitelyOffscreenBySourceWindow(
            tool: pattern.tool,
            startIndex: pattern.start.index,
            endIndex: pattern.end.index,
            visibleStartIndex: visibleStartIndex,
            visibleEndIndex: visibleEndIndex)) {
        continue;
      }

      final x1 = sourceX(pattern.start.index);
      final x2 = sourceX(pattern.end.index);
      // Match the painter's exact conservative x-rejection rule.
      // Never cull a selected drawing's handles or an unbounded shape.
      if (i != selectedPatternIndex &&
          ChartLineGeometry.definitelyOffscreenHorizontally(
            tool: pattern.tool, startX: x1, endX: x2,
            plotWidth: plotWidth)) {
        continue;
      }

      if (pattern.tool == ChartDrawingTool.fibonacci) {
        if (ChartLineGeometry.hitFibonacciLevels(
          point: position,
          fromX: math.min(x1, x2),
          levelYs: ChartPattern.fibonacciRatios.map(
              (ratio) => sourceY(pattern.fibonacciPrice(ratio))),
          plot: plot,
          touchRadius: touchRadius,
        )) return i;
        continue;
      }

      final y1 = sourceY(pattern.start.price);
      final y2 = sourceY(pattern.end.price);
      final anchor = pattern.offsetAnchor;
      final offset = anchor == null ? null : Offset(
        sourceX(anchor.index), sourceY(anchor.price));
      final strokes = ChartLineGeometry.strokes(
        tool: pattern.tool,
        start: Offset(x1, y1),
        end: Offset(x2, y2),
        offset: offset,
        bounds: plot,
      );
      for (final stroke in strokes) {
        if (ChartLineGeometry.distanceToStroke(position, stroke)
            <= touchRadius) return i;
      }
    }
    return null;
  }
}
