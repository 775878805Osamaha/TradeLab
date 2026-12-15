import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('directional tip is second anchor; independent visible wings can be hit',
      () {
    const a = Offset(10, 30);
    const b = Offset(110, 30);
    expect(pineArrowWings(a, b, 4), [
      (b, const Offset(96, 38.4)),
      (b, const Offset(96, 21.6)),
    ]);
    expect(pineArrowWings(b, a, 4).first, (a, const Offset(24, 21.6)));
    expect(pineArrowWings(a, a, 4), isEmpty);
    const arrow = PineWitnessTrend(
      (openUtcMs: 1000, price: 10.0),
      (openUtcMs: 3000, price: 20.0),
      kind: PineWitnessDrawingKind.arrow,
      strokeWidth: 6,
    );
    final scale = ChartPriceScale(0, 40, 120);
    expect(arrow.hitBody(const Offset(94, 42), a, b, scale), isTrue);
    expect(arrow.hitBody(const Offset(94, 55), a, b, scale), isFalse);
    const viewport = ChartViewport(barWidth: 10, rightMarginBars: 1);
    const plot = Size(150, 120);
    expect(arrow.endpoints([1000, 2000], viewport, scale, plot), isNull);
    expect(
        arrow.endpoints([1000, 2000, 3000], viewport, scale, plot), isNotNull);
  });

  test(
      'angle measures rendered horizontal reference, not mixed price/time units',
      () {
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(25, -25)), 45);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(25, 25)), -45);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(-25, -25)), 135);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(-25, 0)), 180);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(0, -25)), 90);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(100, -25)),
        closeTo(14.0362434679, 1e-8));
    expect(pineProjectedTrendAngle(Offset.zero, Offset.zero), isNull);
    expect(pineProjectedTrendAngle(Offset.zero, const Offset(double.nan, 0)),
        isNull);
  });
}
