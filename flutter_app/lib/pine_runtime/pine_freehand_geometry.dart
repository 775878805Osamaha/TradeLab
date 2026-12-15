part of 'pine_viewport_gesture_pane.dart';

/// Recorder X retains sub-candle precision relative to an authoritative
/// revealed candle. It is never promoted to a fabricated market timestamp.
typedef PineFreehandSample = ({PineWitnessAnchor anchor, double fraction});

final class PineFreehandGeometry {
  const PineFreehandGeometry._(this.points, this.clip);
  static const maxSamples = 96;
  final List<Offset> points;
  final Rect clip;

  static double width(PineWitnessDrawingKind kind, double weight) =>
      (kind == PineWitnessDrawingKind.highlighter ? 6 : 2) * weight;

  static bool valid(List<PineFreehandSample> samples) {
    if (samples.length < 2 || samples.length > maxSamples) return false;
    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i];
      if (!sample.anchor.price.isFinite ||
          !sample.fraction.isFinite ||
          sample.fraction < -.5 ||
          sample.fraction > .5 ||
          (i > 0 && samples[i - 1] == sample)) return false;
    }
    return true;
  }

  static PineFreehandSample? pick(Offset p, List<int> times, ChartViewport view,
      ChartPriceScale scale, Size plot) {
    if (!p.isFinite ||
        !plot.isFinite ||
        plot.isEmpty ||
        !(Offset.zero & plot).contains(p) ||
        times.isEmpty) return null;
    // Start drawing only over a revealed candle band, never future whitespace.
    final anchor = PineWitnessTrend.pick(p, times, view, scale, plot);
    if (anchor == null) return null;
    final center = PineWitnessTrend.project(anchor, times, view, scale, plot);
    if (center == null) return null;
    final fraction = ((p.dx - center.dx) / view.barWidth).clamp(-.5, .5);
    return (anchor: anchor, fraction: fraction);
  }

  static PineFreehandGeometry? project(List<PineFreehandSample> samples,
      List<int> times, ChartViewport view, ChartPriceScale scale, Size plot) {
    if (!valid(samples) ||
        times.isEmpty ||
        !plot.isFinite ||
        plot.isEmpty ||
        !view.barWidth.isFinite ||
        view.barWidth <= 0) return null;
    final vertices = <Offset>[];
    for (final sample in samples) {
      final point =
          PineWitnessTrend.project(sample.anchor, times, view, scale, plot);
      if (point == null) return null;
      vertices.add(point.translate(sample.fraction * view.barWidth, 0));
    }
    final first =
        view.chartX(index: 0, candleCount: times.length, plotWidth: plot.width);
    final last = view.chartX(
        index: times.length - 1,
        candleCount: times.length,
        plotWidth: plot.width);
    final clip = (Offset.zero & plot).intersect(Rect.fromLTRB(
        first - view.barWidth / 2, 0, last + view.barWidth / 2, plot.height));
    return clip.isEmpty ? null : PineFreehandGeometry._(vertices, clip);
  }

  static List<PineFreehandSample>? moved(List<PineFreehandSample> source,
      List<int> times, ChartPriceScale scale, double dxInCandles, double dy) {
    if (!valid(source) || !dxInCandles.isFinite || !dy.isFinite) return null;
    final out = <PineFreehandSample>[];
    for (final sample in source) {
      final index =
          PineWitnessTrend._indexOfTime(times, sample.anchor.openUtcMs);
      if (index == null) return null;
      final x = index + sample.fraction + dxInCandles;
      final next = x.round();
      if (next < 0 || next >= times.length) return null;
      final y = scale.y(sample.anchor.price);
      final price = dy == 0 ? sample.anchor.price : scale.price(y + dy);
      if (!y.isFinite || !price.isFinite) return null;
      out.add(
          (anchor: (openUtcMs: times[next], price: price), fraction: x - next));
    }
    return valid(out) ? out : null;
  }

  Iterable<(Offset, Offset)> get segments sync* {
    for (var i = 1; i < points.length; i++) {
      yield (points[i - 1], points[i]);
    }
  }

  bool visible(double width) => segments.any((edge) => clip
      .inflate(width / 2)
      .overlaps(Rect.fromPoints(edge.$1, edge.$2).inflate(.5)));

  bool hit(Offset p, double width) =>
      clip.contains(p) &&
      segments.any((edge) =>
          PineWitnessTrend.distanceToSegment(p, edge.$1, edge.$2) <=
          math.max(7, width / 2 + 2));

  void paint(
      Canvas canvas, Color color, PineWitnessDrawingKind kind, double weight) {
    canvas.save();
    canvas.clipRect(clip);
    // A single path draw composites alpha once even at self-intersections.
    canvas.drawPath(
        Path()..addPolygon(points, false),
        Paint()
          ..color = kind == PineWitnessDrawingKind.highlighter
              ? color.withAlpha(76)
              : color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width(kind, weight)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
    canvas.restore();
  }
}
