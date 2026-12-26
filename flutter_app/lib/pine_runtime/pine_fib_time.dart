part of 'pine_viewport_gesture_pane.dart';

typedef PineFibTimeMark = ({
  double index,
  double x,
  double ratio,
  String name,
  bool outsideTape,
});

/// Vertical annotations use signed revealed candle displacement. A mark
/// outside the tape is only a viewport decoration, without a timestamp.
final class PineFibTimeGeometry {
  const PineFibTimeGeometry(this.marks, this.first, this.second);
  final List<PineFibTimeMark> marks;
  final Offset first, second;

  static PineFibTimeGeometry? project(
    PineWitnessTrend drawing,
    Offset first,
    Offset second,
    List<int> revealed,
    ChartViewport viewport,
    Size plot,
  ) {
    final a = PineWitnessTrend._indexOfTime(revealed, drawing.first.openUtcMs);
    final b = PineWitnessTrend._indexOfTime(revealed, drawing.last.openUtcMs);
    final basis = drawing.channelAnchor;
    final origin = drawing.kind == PineWitnessDrawingKind.trendFibTime
        ? basis == null
            ? null
            : PineWitnessTrend._indexOfTime(revealed, basis.openUtcMs)
        : a;
    if (a == null || b == null || origin == null || a == b) return null;
    final displacement = (b - a) * (drawing.fibReverse ? -1 : 1);
    final originX = viewport.chartX(
        index: origin, candleCount: revealed.length, plotWidth: plot.width);
    final marks = <PineFibTimeMark>[];
    for (var slot = 0; slot < drawing.levels.ratios.length; slot++) {
      if (!drawing.hasLevel(slot)) continue;
      final ratio = drawing.levels.ratios[slot];
      final delta = displacement * ratio;
      final index = origin + delta;
      final x = originX + delta * viewport.barWidth;
      if (!index.isFinite || !x.isFinite || x < 0 || x > plot.width) continue;
      marks.add((
        index: index,
        x: x,
        ratio: ratio,
        name: drawing.levels.names[slot],
        outsideTape: index < 0 || index > revealed.length - 1
      ));
    }
    marks.sort((a, b) => a.x.compareTo(b.x));
    return PineFibTimeGeometry(List.unmodifiable(marks), first, second);
  }

  bool visible(Size plot, {required bool guide}) =>
      marks.isNotEmpty ||
      (guide &&
          PineWitnessDrawingProjection.hasVisibleExtent(first, second, plot));

  bool hit(Offset p, {required bool guide, required bool fill}) {
    if (guide && PineWitnessTrend.distanceToSegment(p, first, second) <= 8)
      return true;
    if (marks.any((mark) => (mark.x - p.dx).abs() <= 6)) return true;
    if (!fill) return false;
    for (var i = 1; i < marks.length; i++) {
      final a = marks[i - 1], b = marks[i];
      if (!a.outsideTape && !b.outsideTape && p.dx > a.x && p.dx < b.x) {
        return true;
      }
    }
    return false;
  }

  static String label(PineFibTimeMark mark, {required bool arabic}) {
    final value = mark.ratio.toString();
    final ratio =
        value.endsWith('.0') ? value.substring(0, value.length - 2) : value;
    return [
      if (mark.outsideTape) arabic ? 'إسقاط زمني' : 'Time projection',
      arabic ? '\u2066$ratio\u2069' : ratio,
      if (mark.name.isNotEmpty) mark.name,
    ].join(' · ');
  }
}
