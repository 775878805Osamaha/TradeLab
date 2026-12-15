import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 10, 30, 40, 50, 100, 130, 180];
  const a = (openUtcMs: 10, price: 100.0);
  const b = (openUtcMs: 130, price: 110.0);
  const c = (openUtcMs: 40, price: 170.0);
  const d = (openUtcMs: 100, price: 70.0);
  const viewport = ChartViewport(barWidth: 23, rightMarginBars: 1);
  const plot = Size(240, 140);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  const simple = PineWitnessTrend(a, b,
      kind: PineWitnessDrawingKind.curve, channelAnchor: c);
  const double = PineWitnessTrend(a, b,
      kind: PineWitnessDrawingKind.doubleCurve,
      channelAnchor: c,
      fourthAnchor: d,
      pathArrows: 3);

  test(
      'curve has a quadratic midpoint; two separate bends yield a cubic midpoint',
      () {
    for (final scale in const [
      ChartPriceScale(50, 190, 140),
      ChartPriceScale(50, 190, 140, logarithmic: true, inverted: true),
    ]) {
      final q = PineWitnessDrawingProjection.project(
              simple, times, viewport, scale, plot)!
          .curved!;
      final cubic = PineWitnessDrawingProjection.project(
              double, times, viewport, scale, plot)!
          .curved!;
      Offset at(PineWitnessAnchor p) => Offset(
            viewport.chartX(
                index: times.indexOf(p.openUtcMs),
                candleCount: times.length,
                plotWidth: plot.width),
            scale.y(p.price),
          );
      final am = at(a), bm = at(b), cm = at(c), dm = at(d);
      final midpointQuadratic = (am + cm * 2 + bm) / 4;
      final midpointCubic = (am + cm * 3 + dm * 3 + bm) / 8;
      expect(q.samples.any((p) => (p - midpointQuadratic).distance < 1e-9),
          isTrue);
      expect(cubic.samples.any((p) => (p - midpointCubic).distance < 1e-9),
          isTrue);
      expect(cubic.samples.first, am);
      expect(cubic.samples.last, bm);
      expect(cubic.samples.length, lessThanOrEqualTo(129));
      expect(cubic.controls, [am, bm, cm, dm]);
      expect(cubic.tips(2).first.$1, am);
      expect(cubic.tips(2).last.$1, bm);
      expect(q.hit(midpointQuadratic, 2, fill: false), isTrue);
      expect(q.hit(const Offset(6, 6), 2, fill: false), isFalse);
      expect(
          PineWitnessDrawingProjection.project(
              double,
              times.where((t) => t != d.openUtcMs).toList(),
              viewport,
              scale,
              plot),
          isNull);
      final updated =
          double.copyWith(fourthAnchor: (openUtcMs: d.openUtcMs, price: 90.0));
      final after = PineWitnessDrawingProjection.project(
              updated, times, viewport, scale, plot)!
          .curved!;
      expect(after.controls.take(3), cubic.controls.take(3));
      expect(after.samples, isNot(cubic.samples));
    }
  });

  test('fourth known control and endpoint arrows survive bounded v1 shelf', () {
    final raw = PineDrawingShelfCodec.encode(scope, [simple, double], times);
    final decoded = PineDrawingShelfCodec.decode(scope, raw, times);
    expect(decoded.first.fourthAnchor, isNull);
    expect(decoded.last.fourthAnchor, d);
    expect(decoded.last.pathArrows, 3);
    final malformed = jsonDecode(raw) as Map;
    (malformed['drawings'] as List).last['fourth'] = null;
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(malformed), times),
        throwsFormatException);
    expect(
        () => PineDrawingShelfCodec.decode(
            scope, raw, times.where((t) => t != 100).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final shifted = double.translated(
        times, const ChartPriceScale(50, 190, 140),
        barDelta: 1, verticalPixels: 0)!;
    expect(shifted.fourthAnchor, (openUtcMs: b.openUtcMs, price: d.price));
  });
}
