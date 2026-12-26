part of 'pine_viewport_gesture_pane.dart';

typedef PineHarmonicRatio = ({String name, double value});

/// Pure point order, original-price ratios, and original candle ordinals.
final class PineHarmonicGeometry {
  const PineHarmonicGeometry(this.points, this.labels, this.ratios);
  final List<Offset> points;
  final String labels;
  final List<PineHarmonicRatio> ratios;

  static List<PineWitnessAnchor> anchors(PineWitnessTrend drawing) => [
        drawing.first,
        drawing.last,
        if (drawing.channelAnchor case final point?) point,
        if (drawing.fourthAnchor case final point?) point,
        if (drawing.fifthAnchor case final point?) point,
      ];

  static bool nextAllowed(
      List<PineWitnessAnchor> points, PineWitnessAnchor next) {
    if (!next.price.isFinite) return false;
    if (points.isEmpty) return true;
    final last = points.last;
    final step = next.price - last.price;
    if (next.openUtcMs <= last.openUtcMs || step == 0 || !step.isFinite)
      return false;
    if (points.length == 1) return true;
    return step.isNegative != (last.price < points[points.length - 2].price);
  }

  static bool valid(
      PineWitnessDrawingKind kind, List<PineWitnessAnchor> points) {
    if (!kind.isHarmonic || points.length != kind.patternLabels.length)
      return false;
    for (var i = 0; i < points.length; i++) {
      if (!nextAllowed(points.take(i).toList(), points[i])) return false;
    }
    return true;
  }

  static List<PineHarmonicRatio>? measure(
      PineWitnessTrend drawing, List<int> times) {
    final points = anchors(drawing);
    if (!valid(drawing.kind, points) ||
        drawing.channelAnchor == null ||
        drawing.fourthAnchor == null ||
        (drawing.kind == PineWitnessDrawingKind.abcd) !=
            (drawing.fifthAnchor == null)) return null;
    final index = [
      for (final p in points) PineWitnessTrend._indexOfTime(times, p.openUtcMs),
    ];
    if (index.any((i) => i == null)) return null;
    double p(int i, int j) => (points[i].price - points[j].price).abs();
    final values = switch (drawing.kind) {
      PineWitnessDrawingKind.abcd => [
          (name: 'CD/AB', value: p(3, 2) / p(1, 0)),
          (name: 'CD/BC', value: p(3, 2) / p(2, 1)),
          (
            name: 'bars CD/AB',
            value: (index[3]! - index[2]!) / (index[1]! - index[0]!)
          ),
          (
            name: 'UTC CD/AB',
            value: (points[3].openUtcMs - points[2].openUtcMs) /
                (points[1].openUtcMs - points[0].openUtcMs)
          ),
        ],
      PineWitnessDrawingKind.xabcd => [
          (name: 'AB/XA', value: p(2, 1) / p(1, 0)),
          (name: 'BC/AB', value: p(3, 2) / p(2, 1)),
          (name: 'CD/BC', value: p(4, 3) / p(3, 2)),
          (name: 'AD/XA', value: p(4, 1) / p(1, 0)),
        ],
      PineWitnessDrawingKind.cypher => [
          (name: 'AB/XA', value: p(2, 1) / p(1, 0)),
          (name: 'XC/XA', value: p(3, 0) / p(1, 0)),
          (name: 'CD/XC', value: p(4, 3) / p(3, 0)),
        ],
      _ => const <PineHarmonicRatio>[],
    };
    // A zero XC denominator, for example, is undefined, not a 0 ratio.
    return List.unmodifiable(values.where((value) => value.value.isFinite));
  }

  static PineHarmonicGeometry? project(
      PineWitnessTrend drawing,
      List<int> times,
      ChartViewport viewport,
      ChartPriceScale scale,
      Size plot) {
    final values = measure(drawing, times);
    if (values == null) return null;
    final screen = <Offset>[];
    for (final anchor in anchors(drawing)) {
      final x = PineWitnessTrend.project(anchor, times, viewport, scale, plot);
      if (x == null) return null;
      screen.add(x);
    }
    return PineHarmonicGeometry(
        List.unmodifiable(screen), drawing.kind.patternLabels, values);
  }

  Iterable<(Offset, Offset)> get legs sync* {
    for (var i = 1; i < points.length; i++) {
      yield (points[i - 1], points[i]);
    }
  }

  Iterable<List<Offset>> get triangles sync* {
    if (points.length != 5) return;
    yield points.sublist(0, 3);
    yield points.sublist(2);
  }

  bool visible(Size plot) => legs.any((leg) =>
      PineWitnessDrawingProjection.hasVisibleExtent(leg.$1, leg.$2, plot));

  bool hit(Offset at, {required bool fill}) {
    if (legs.any(
        (leg) => PineWitnessTrend.distanceToSegment(at, leg.$1, leg.$2) <= 8)) {
      return true;
    }
    return fill &&
        triangles.any(
            (triangle) => (Path()..addPolygon(triangle, true)).contains(at));
  }

  String get summary => ratios
      .map((value) => '${value.name} ${value.value.toStringAsFixed(3)}')
      .join(' · ');
}
