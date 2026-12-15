import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const x = (openUtcMs: 0, price: 100.0);
  const a = (openUtcMs: 10, price: 200.0);
  const b = (openUtcMs: 50, price: 150.0);
  const c = (openUtcMs: 80, price: 230.0);
  const d = (openUtcMs: 140, price: 127.82);
  const times = [0, 10, 30, 50, 70, 80, 140, 200];
  const viewport = ChartViewport(barWidth: 17, rightMarginBars: 1);
  const scale = ChartPriceScale(90, 260, 155);
  const logAxis =
      ChartPriceScale(90, 260, 155, logarithmic: true, inverted: true);
  const plot = Size(180, 155);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  test('ABCD separates candle length from elapsed UTC over gaps', () {
    const draw = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.abcd, channelAnchor: c, fourthAnchor: d);
    final ratios = {
      for (final r in PineHarmonicGeometry.measure(draw, times)!)
        r.name: r.value,
    };
    expect(ratios['CD/AB'], closeTo(102.18 / 50, 1e-12));
    expect(ratios['CD/BC'], closeTo(102.18 / 80, 1e-12));
    expect(ratios['bars CD/AB'], 0.5);
    expect(ratios['UTC CD/AB'], 1.5);
    final model = PineWitnessDrawingProjection.project(
            draw, times, viewport, scale, plot)!
        .harmonic!;
    expect(model.points, hasLength(4));
    expect(model.triangles, isEmpty);
    expect(model.hit(model.points.last, fill: false), isTrue);
    expect(PineHarmonicGeometry.measure(draw.copyWith(fourthAnchor: c), times),
        isNull);
    expect(
        PineHarmonicGeometry.measure(
            draw.copyWith(fourthAnchor: (openUtcMs: d.openUtcMs, price: 240.0)),
            times),
        isNull);
  });

  test('XABCD and Cypher keep original-price ratios and every revealed anchor',
      () {
    const cypher = PineWitnessTrend(x, a,
        kind: PineWitnessDrawingKind.cypher,
        channelAnchor: b,
        fourthAnchor: c,
        fifthAnchor: d);
    const xabcd = PineWitnessTrend(x, a,
        kind: PineWitnessDrawingKind.xabcd,
        channelAnchor: b,
        fourthAnchor: c,
        fifthAnchor: d);
    final linear = PineWitnessDrawingProjection.project(
            cypher, times, viewport, scale, plot)!
        .harmonic!;
    final log = PineWitnessDrawingProjection.project(
            cypher, times, viewport, logAxis, plot)!
        .harmonic!;
    expect(log.ratios, linear.ratios);
    expect(log.points.last.dy, logAxis.y(d.price));
    expect(log.ratios.map((r) => r.name), ['AB/XA', 'XC/XA', 'CD/XC']);
    expect(log.ratios[0].value, .5);
    expect(log.ratios[1].value, 1.3);
    expect(log.ratios[2].value, closeTo(.786, 1e-12));
    expect(log.triangles.length, 2);
    expect(PineHarmonicGeometry.measure(xabcd, times)!.map((r) => r.name),
        ['AB/XA', 'BC/AB', 'CD/BC', 'AD/XA']);
    expect(
        PineWitnessDrawingProjection.project(
            cypher, times.take(6).toList(), viewport, scale, plot),
        isNull);
    expect(
        PineWitnessDrawingProjection.project(cypher,
            times.where((t) => t != 80).toList(), viewport, scale, plot),
        isNull);
    expect(
        cypher
            .translated(times, scale, barDelta: 1, verticalPixels: 0)!
            .fifthAnchor,
        (openUtcMs: 200, price: d.price));
    expect(cypher.translated(times, scale, barDelta: 2, verticalPixels: 0),
        isNull);
    final raw = PineDrawingShelfCodec.encode(
        scope, [cypher.copyWith(patternRatiosVisible: false)], times);
    final restored = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(restored.fifthAnchor, d);
    expect(restored.fourthAnchor, c);
    expect(restored.patternRatiosVisible, isFalse);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(6).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final malformed = jsonDecode(raw) as Map;
    (malformed['drawings'] as List).first['fifth'] = [80, 127.82];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(malformed), times),
        throwsFormatException);
  });
}
