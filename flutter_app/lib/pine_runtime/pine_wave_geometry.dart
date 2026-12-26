part of 'pine_viewport_gesture_pane.dart';

/// Manual labels on user-picked candle opens. No wave detection, forecast, or
/// insertion of missing bars. The start marker "0" is a Preview convention.
final class PineWaveGeometry {
  const PineWaveGeometry._(
      this.points, this.labels, this.clip, this.visibleLegs);
  final List<Offset> points;
  final String labels;
  final Rect clip;
  final List<(Offset, Offset)> visibleLegs;

  static List<PineWitnessAnchor> anchors(PineWitnessTrend line) =>
      [line.first, line.last, ...line.extraPathAnchors];

  static bool canAppend(
          List<PineWitnessAnchor> draft, PineWitnessAnchor point) =>
      point.price.isFinite &&
      (draft.isEmpty || point.openUtcMs > draft.last.openUtcMs);

  static bool valid(
      PineWitnessDrawingKind kind, List<PineWitnessAnchor> points) {
    if (!kind.isWave || points.length != kind.waveLabels.length) return false;
    for (var i = 0; i < points.length; i++) {
      if (!points[i].price.isFinite ||
          (i > 0 && points[i].openUtcMs <= points[i - 1].openUtcMs))
        return false;
    }
    return true;
  }

  static PineWaveGeometry? project(PineWitnessTrend line, List<int> times,
      ChartViewport view, ChartPriceScale scale, Size plot) {
    final source = anchors(line);
    if (!valid(line.kind, source) ||
        times.isEmpty ||
        !plot.isFinite ||
        plot.isEmpty) return null;
    final points = <Offset>[];
    for (final raw in source) {
      final point = PineWitnessTrend.project(raw, times, view, scale, plot);
      if (point == null) return null;
      points.add(point);
    }
    final first =
        view.chartX(index: 0, candleCount: times.length, plotWidth: plot.width);
    final last = view.chartX(
        index: times.length - 1,
        candleCount: times.length,
        plotWidth: plot.width);
    final clip = (Offset.zero & plot).intersect(Rect.fromLTRB(
      first - view.barWidth / 2,
      0,
      last + view.barWidth / 2,
      plot.height,
    ));
    return PineWaveGeometry._(
        List.unmodifiable(points),
        line.kind.waveLabels,
        clip,
        List.unmodifiable([
          for (var i = 1; i < points.length; i++)
            if (_clipPineDrawingLine(points[i - 1], points[i], clip)
                case final leg?)
              leg,
        ]));
  }

  Iterable<(Offset, Offset)> get legs sync* {
    for (var i = 1; i < points.length; i++) {
      yield (points[i - 1], points[i]);
    }
  }

  bool get visible => visibleLegs.isNotEmpty;

  bool hit(Offset at, double width) =>
      clip.contains(at) &&
      visibleLegs.any((leg) =>
          PineWitnessTrend.distanceToSegment(at, leg.$1, leg.$2) <=
          math.max(width + 3, 7));

  bool isConnector(int pointIndex) => labels[pointIndex] == 'X';

  String semanticPoint(int i, {required bool arabic}) {
    if (!isConnector(i)) {
      return arabic ? 'نقطة الموجة ${labels[i]}' : 'Wave point ${labels[i]}';
    }
    // Triple combo has two distinct X anchors despite the same visual label.
    final ordinal = labels.substring(0, i + 1).split('X').length - 1;
    return arabic ? 'وصلة الموجة X، رقم $ordinal' : 'Wave connector X $ordinal';
  }

  /// Offset labels toward the outside of the local move. Screen Y, not raw
  /// price ordering, is used for the orientation so inverted scales read well.
  Offset labelOrigin(int i) {
    final p = points[i];
    final reference = i == 0
        ? points[1].dy
        : i == points.length - 1
            ? points[i - 1].dy
            : (points[i - 1].dy + points[i + 1].dy) / 2;
    return p.translate(3, p.dy <= reference ? -17 : 4);
  }
}
