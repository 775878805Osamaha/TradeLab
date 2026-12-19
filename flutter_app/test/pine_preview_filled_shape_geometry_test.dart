import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(180, 140);
  const viewport = ChartViewport(barWidth: 20, rightMarginBars: 1);
  const a = (openUtcMs: 1000, price: 130.0);
  const b = (openUtcMs: 3000, price: 130.0);
  const c = (openUtcMs: 4000, price: 170.0);
  const times = [0, 1000, 2000, 3000, 4000, 5000];
  const scales = [
    ChartPriceScale(80, 240, 140),
    ChartPriceScale(80, 240, 140, logarithmic: true, inverted: true),
  ];

  test('elliptical fill excludes rectangle corner in every price mode', () {
    const oval = PineWitnessTrend(a, c, kind: PineWitnessDrawingKind.ellipse);
    expect(PineWitnessTrend.hasArea(oval.kind, a, b), isFalse);
    for (final scale in scales) {
      final projected = PineWitnessDrawingProjection.project(
          oval, times, viewport, scale, plot)!;
      expect(projected.hitFilledShape(oval.kind, projected.ellipseBounds.center),
          isTrue);
      expect(projected.hitFilledShape(oval.kind, projected.ellipseBounds.topLeft),
          isFalse);
      expect(PineWitnessDrawingProjection.project(
          oval, times.take(4).toList(), viewport, scale, plot), isNull);
    }
  });

  test('triangle requires three revealed noncollinear points and three handles',
      () {
    const triangle = PineWitnessTrend(a, b, channelAnchor: c,
        kind: PineWitnessDrawingKind.triangle);
    for (final scale in scales) {
      final projected = PineWitnessDrawingProjection.project(
          triangle, times, viewport, scale, plot)!;
      final third = projected.control!;
      final center = (projected.first + projected.last + third) / 3;
      expect(projected.hitFilledShape(triangle.kind, center), isTrue);
      expect(projected.hitFilledShape(triangle.kind, const Offset(4, 4)), isFalse);
      expect(triangle.controlPoints(projected.first, projected.last, plot, third),
          [projected.first, projected.last, third]);
      expect(PineWitnessDrawingProjection.project(
          triangle, times.take(4).toList(), viewport, scale, plot), isNull);
      final degenerate =
          triangle.copyWith(channelAnchor: (openUtcMs: 4000, price: a.price));
      expect(PineWitnessDrawingProjection.project(
          degenerate, times, viewport, scale, plot), isNull);
    }
  });
}
