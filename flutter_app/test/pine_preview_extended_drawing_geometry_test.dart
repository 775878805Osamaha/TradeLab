import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(120, 100);
  const times = [0, 1000, 5000, 6000, 9000, 14000, 18000, 20000];
  const view = ChartViewport(barWidth: 12, rightMarginBars: 1);
  const a = (openUtcMs: 6000, price: 125.0);
  const b = (openUtcMs: 14000, price: 120.0);
  const prices = [
    ChartPriceScale(80, 200, 100),
    ChartPriceScale(80, 200, 100, logarithmic: true, inverted: true),
  ];

  test('ray follows placement orientation and extended stroke clips both ways',
      () {
    for (final scale in prices) {
      final ray = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.ray);
      final projected = PineWitnessDrawingProjection.project(
          ray, times, view, scale, plot)!;
      final forward = projected.strokes(ray.kind, plot).single;
      expect(forward.$1, projected.first);
      expect(forward.$2.dx, closeTo(plot.width, 1e-9));
      final reversed = PineWitnessTrend(b, a, kind: ray.kind);
      final reverse =
          PineWitnessDrawingProjection.project(reversed, times, view, scale, plot)!;
      expect(reverse.strokes(ray.kind, plot).single.$2.dx, closeTo(0, 1e-9));

      final line = PineWitnessTrend(
          a, b, kind: PineWitnessDrawingKind.extendedLine);
      final model = PineWitnessDrawingProjection.project(
          line, times, view, scale, plot)!;
      final (start, end) = model.strokes(line.kind, plot).single;
      expect(start.dx, closeTo(0, 1e-9));
      expect(end.dx, closeTo(plot.width, 1e-9));
      expect(line.controlPoints(model.first, model.last, plot, null),
          [projected.first, projected.last]);
      expect(PineWitnessDrawingProjection.project(
          line, times.take(5).toList(), view, scale, plot), isNull);
      final degenerate = PineWitnessTrend(a, a, kind: ray.kind);
      expect(PineWitnessDrawingProjection.project(
          degenerate, times, view, scale, plot)!
          .strokes(ray.kind, plot), isEmpty);
    }
  });

  test('cross projects independent arms and never clamps its handle', () {
    const cross = PineWitnessTrend(
        a, a, kind: PineWitnessDrawingKind.crossLine);
    for (final scale in prices) {
      final model = PineWitnessDrawingProjection.project(
          cross, times, view, scale, plot)!;
      final point = model.first;
      expect(model.strokes(cross.kind, plot), [
        (Offset(0, point.dy), Offset(plot.width, point.dy)),
        (Offset(point.dx, 0), Offset(point.dx, plot.height)),
      ]);
      final offscreen = PineWitnessDrawingProjection.project(
          cross, times, const ChartViewport(barWidth: 12, scrollBars: 30),
          scale, plot)!;
      expect(offscreen.strokes(cross.kind, plot).length, 1);
      expect(PineWitnessTrend.nearestVisibleHandle(Offset(0, offscreen.first.dy),
          plot, cross.controlPoints(offscreen.first, offscreen.last, plot, null)),
          isNull);
      expect(PineWitnessDrawingProjection.project(
          cross, times.take(3).toList(), view, scale, plot), isNull);
    }
  });
}
