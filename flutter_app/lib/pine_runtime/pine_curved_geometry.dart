part of 'pine_viewport_gesture_pane.dart';

/// Official tool behavior describes one/two editable bend points. Preview
/// uses a documented quadratic/cubic Bézier in projected chart coordinates.
final class PineCurvedGeometry {
  const PineCurvedGeometry._(this.controls, this.samples, this.arrows);
  final List<Offset> controls, samples; // [start, end, handle A, handle B?]
  final int arrows;
  static const maxDepth = 7;

  static PineCurvedGeometry? project(PineWitnessTrend shape, List<int> times,
      ChartViewport viewport, ChartPriceScale scale, Size plot) {
    final third = shape.channelAnchor, fourth = shape.fourthAnchor;
    if (!shape.kind.isCurved ||
        shape.first == shape.last ||
        third == null ||
        (shape.kind == PineWitnessDrawingKind.doubleCurve) != (fourth != null))
      return null;
    final controls = <Offset>[];
    for (final anchor in [
      shape.first,
      shape.last,
      third,
      if (fourth != null) fourth
    ]) {
      final projected =
          PineWitnessTrend.project(anchor, times, viewport, scale, plot);
      if (projected == null || !projected.isFinite) return null;
      controls.add(projected);
    }
    if ((controls.first - controls[1]).distance < .5) return null;
    final ordered = [
      controls[0],
      controls[2],
      if (controls.length == 4) controls[3],
      controls[1]
    ];
    final samples = <Offset>[ordered.first];
    void divide(List<Offset> points, int depth) {
      if (depth == maxDepth ||
          points.skip(1).take(points.length - 2).every((p) =>
              PineWitnessTrend.distanceToSegment(
                  p, points.first, points.last) <=
              .35)) {
        samples.add(points.last);
        return;
      }
      var level = points;
      final left = <Offset>[level.first];
      final right = <Offset>[level.last];
      while (level.length > 1) {
        level = [
          for (var i = 1; i < level.length; i++)
            level[i - 1] * .5 + level[i] * .5
        ];
        left.add(level.first);
        right.add(level.last);
      }
      divide(left, depth + 1);
      divide(right.reversed.toList(), depth + 1);
    }

    divide(ordered, 0);
    return PineCurvedGeometry._(List.unmodifiable(controls),
        List.unmodifiable(samples), shape.pathArrows);
  }

  Iterable<(Offset, Offset)> get segments sync* {
    for (var i = 1; i < samples.length; i++) yield (samples[i - 1], samples[i]);
  }

  Iterable<(Offset, Offset)> tips(double width) sync* {
    if ((arrows & PinePolylineGeometry.startArrow) != 0) {
      final c = controls[2] == controls[0] ? samples[1] : controls[2];
      yield* pineArrowWings(c, controls[0], width);
    }
    if ((arrows & PinePolylineGeometry.endArrow) != 0) {
      final candidate = controls.last;
      final c =
          candidate == controls[1] ? samples[samples.length - 2] : candidate;
      yield* pineArrowWings(c, controls[1], width);
    }
  }

  Path get band => Path()..addPolygon(samples, true);

  bool visible(Size plot, double width, {required bool fill}) {
    bool inPlot((Offset, Offset) e) =>
        PineWitnessDrawingProjection.hasVisibleExtent(e.$1, e.$2, plot);
    return segments.any(inPlot) ||
        tips(width).any(inPlot) ||
        (fill && band.contains(Offset(plot.width / 2, plot.height / 2)));
  }

  bool hit(Offset p, double width, {required bool fill}) {
    bool near((Offset, Offset) e) =>
        PineWitnessTrend.distanceToSegment(p, e.$1, e.$2) <= 7;
    return segments.any(near) ||
        tips(width).any(near) ||
        (fill && band.contains(p));
  }
}
