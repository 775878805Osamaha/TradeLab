import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('rectangle preserves its first edge and uses signed perpendicular width',
      () {
    const clip = Rect.fromLTRB(1, 0, 135, 160);
    const a = Offset(44, 30);
    const b = Offset(104, 110);
    const c = Offset(24, 145);
    final model = PineOrientedShape.rectangle(a, b, c, clip)!;
    final (p, q, r, s) = (
      model.corners[0],
      model.corners[1],
      model.corners[2],
      model.corners[3]
    );
    expect(p, a);
    expect(q, b);
    final edge = b - a;
    final width = r - q;
    expect(edge.dx * width.dx + edge.dy * width.dy, closeTo(0, 1e-9));
    expect(width.dx, closeTo(-68, 1e-9));
    expect(width.dy, closeTo(51, 1e-9));
    expect(s.dx, closeTo(p.dx + width.dx, 1e-9));
    expect(s.dy, closeTo(p.dy + width.dy, 1e-9));
    expect(model.hit(const Offset(40, 90), fill: true), isTrue);
    expect(model.hit(const Offset(40, 90), fill: false), isFalse);
    expect(model.hit(const Offset(0, 90), fill: true), isFalse);
    expect(PineOrientedShape.rectangle(a, b, (a + b) / 2, clip), isNull);
    final opposite = PineOrientedShape.rectangle(a, b, a - (c - a), clip)!;
    expect(opposite.corners.last.dx, closeTo(112, 1e-9));
  });

  test('circle stays round, clips at the reveal fence and rejects missing rim',
      () {
    const times = [0, 1000, 4000, 7000, 11000];
    const chart = ChartViewport(barWidth: 20, rightMarginBars: 2);
    const plot = Size(180, 120);
    const drawing = PineWitnessTrend(
        (openUtcMs: 7000, price: 120.0), (openUtcMs: 11000, price: 170.0),
        kind: PineWitnessDrawingKind.circle);
    for (final scale in const [
      ChartPriceScale(90, 190, 120),
      ChartPriceScale(90, 190, 120, logarithmic: true, inverted: true),
    ]) {
      final model = PineWitnessDrawingProjection.project(
          drawing, times, chart, scale, plot)!;
      final shape = model.orientedShape!;
      final midpoint = shape.controls.first;
      final radius = shape.radius!;
      expect(shape.bounds.width, closeTo(shape.bounds.height, 1e-10));
      expect(radius, closeTo((shape.controls[1] - midpoint).distance, 1e-10));
      expect(shape.clip.right,
          chart.chartX(index: 4, candleCount: 5, plotWidth: plot.width));
      expect(shape.hit(Offset(shape.clip.right + 1, midpoint.dy), fill: true),
          isFalse);
      expect(shape.hit(midpoint, fill: true), isTrue);
      expect(shape.hit(midpoint, fill: false), isFalse);
      for (final (a, b) in shape.visibleArcSegments) {
        expect(a.dx, lessThanOrEqualTo(shape.clip.right + 1e-7));
        expect(b.dx, lessThanOrEqualTo(shape.clip.right + 1e-7));
        expect((a - midpoint).distance, closeTo(radius, 1e-7));
      }
      expect(
          PineWitnessDrawingProjection.project(
              drawing, times.take(4).toList(), chart, scale, plot),
          isNull);
    }
  });
}
