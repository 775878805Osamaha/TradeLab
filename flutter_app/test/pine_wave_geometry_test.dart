import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [1000, 2000, 4000, 9000, 10000, 15000, 25000, 30000];
  const chart = ChartViewport(barWidth: 28, rightMarginBars: 1);
  const plot = Size(280, 170);
  const scale =
      ChartPriceScale(40, 270, 170, logarithmic: true, inverted: true);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  const prices = [90.0, 160.0, 110.0, 250.0, 170.0, 215.0];

  PineWitnessTrend line(PineWitnessDrawingKind kind) {
    final points = [
      for (var j = 0; j < kind.waveLabels.length; j++)
        (openUtcMs: times[j + 1], price: prices[j]),
    ];
    return PineWitnessTrend(points[0], points[1],
        kind: kind, extraPathAnchors: points.skip(2).toList());
  }

  test(
      'manual wave legs follow original candles/prices across feed gaps on an inverted log scale',
      () {
    for (final (kind, labels) in const [
      (PineWitnessDrawingKind.elliottImpulse, '012345'),
      (PineWitnessDrawingKind.elliottCorrection, '0ABC'),
      (PineWitnessDrawingKind.elliottTriangle, '0ABCDE'),
    ]) {
      final wave = line(kind);
      final rendered =
          PineWaveGeometry.project(wave, times, chart, scale, plot)!;
      expect(rendered.labels, labels);
      expect(rendered.legs, hasLength(labels.length - 1));
      for (var i = 0; i < labels.length; i++) {
        final expectedX = 280 - (times.length - (i + 1) - .5 + 1) * 28;
        expect(rendered.points[i].dx, closeTo(expectedX, .000001));
        expect(rendered.points[i].dy, closeTo(scale.y(prices[i]), .000001));
      }
      final leg = rendered.legs.first;
      expect(rendered.hit(Offset.lerp(leg.$1, leg.$2, .55)!, 2), isTrue);
      expect(rendered.hit(const Offset(279, 100), 2), isFalse);
      expect(
          PineWaveGeometry.project(
              wave, times.take(labels.length).toList(), chart, scale, plot),
          isNull);
      final moved =
          wave.translated(times, scale, barDelta: 1, verticalPixels: 5)!;
      final translated =
          PineWaveGeometry.project(moved, times, chart, scale, plot)!;
      for (var i = 0; i < labels.length; i++) {
        expect(translated.points[i].dx - rendered.points[i].dx,
            closeTo(28, .000001));
        expect(translated.points[i].dy - rendered.points[i].dy,
            closeTo(5, .000001));
      }
    }
  });

  test('offscreen wave corner cannot steal hit; clipped legs remain selectable',
      () {
    const tape = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    const view = ChartViewport(barWidth: 25, rightMarginBars: 0);
    const pane = Size(100, 100);
    const priceScale = ChartPriceScale(0, 100, 100);
    const hidden = PineWitnessTrend(
      (openUtcMs: 6, price: 92.0),
      (openUtcMs: 8, price: 142.0),
      kind: PineWitnessDrawingKind.elliottCorrection,
      extraPathAnchors: [
        (openUtcMs: 9, price: 146.0),
        (openUtcMs: 10, price: 147.0)
      ],
    );
    PineWaveGeometry project(PineWitnessTrend drawing) =>
        PineWaveGeometry.project(drawing, tape, view, priceScale, pane)!;

    final offscreen = project(hidden);
    expect(offscreen.legs, hasLength(3)); // original controls are preserved
    expect(offscreen.visible, isFalse);
    expect(offscreen.hit(const Offset(1, 1), 2), isFalse);

    final crossing =
        project(hidden.copyWith(first: (openUtcMs: 6, price: 50.0)));
    expect(crossing.visibleLegs, hasLength(1));
    final (start, end) = crossing.visibleLegs.single;
    expect(start.dx, closeTo(0, 1e-9));
    expect(end.dy, closeTo(0, 1e-9));
    expect(crossing.hit(Offset.lerp(start, end, .5)!, 2), isTrue);
  });

  test(
      'v1 persists exact manual anchors and labels, rejects missing, reordered or future controls',
      () {
    final original = line(PineWitnessDrawingKind.elliottTriangle)
        .copyWith(patternLabelsVisible: false);
    final raw = PineDrawingShelfCodec.encode(scope, [original], times);
    final copy = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(PineWaveGeometry.anchors(copy), PineWaveGeometry.anchors(original));
    expect(copy.patternLabelsVisible, isFalse);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(6).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final json = jsonDecode(raw) as Map;
    final row = (json['drawings'] as List).single as Map;
    final saved = List.of(row['vertices'] as List);
    row['vertices'] = saved.reversed.toList();
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    row['vertices'] = saved.take(3).toList();
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    row['vertices'] = saved;
    row['polyClosed'] = true;
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
  });
}
