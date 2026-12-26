import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const a = (openUtcMs: 10, price: 100.0);
  const b = (openUtcMs: 40, price: 120.0);
  const times = [0, 10, 30, 40, 50, 100, 125];
  const plot = Size(230, 140);
  const viewport = ChartViewport(barWidth: 20, rightMarginBars: 2);
  const scales = [
    ChartPriceScale(50, 410, 140),
    ChartPriceScale(50, 410, 140, logarithmic: true, inverted: true),
  ];
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  test('box partitions raw price and candle ordinals independently across gaps',
      () {
    const box = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.gannBox);
    for (final scale in scales) {
      final projected = PineWitnessDrawingProjection.project(
          box, times, viewport, scale, plot)!;
      final gann = projected.gann!;
      expect(gann.pricePerBar, 10);
      expect(gann.paths, hasLength(14));
      final marks = gann.paths.where((path) => path.label == '38.2%').toList();
      expect(marks, hasLength(2));
      final horizontal = marks.first.strokes.single;
      final vertical = marks.last.strokes.single;
      final cash = 107.64;
      expect(horizontal.$1.dy, closeTo(scale.y(cash), 1e-9));
      expect(horizontal.$2.dy, closeTo(scale.y(cash), 1e-9));
      expect(vertical.$1.dx, closeTo(projected.first.dx + 40 * .382, 1e-9));
      expect(vertical.$2.dx, vertical.$1.dx);
      expect(gann.hit(horizontal.$1), isTrue);
      final disabled = PineWitnessDrawingProjection.project(
        box.copyWith(gannMask: PineGannGeometry.diagonals),
        times,
        viewport,
        scale,
        plot,
      )!
          .gann!;
      expect(disabled.paths.any((p) => p.label == '38.2%'), isFalse);
      expect(disabled.paths.any((p) => p.strokes.length > 1), isTrue);
    }
  });

  test(
      'Gann fill is selectable exactly where painted, without widening bare rails',
      () {
    const canvas = Size(420, 420);
    const view = ChartViewport(barWidth: 40, rightMarginBars: 2);
    const box = PineWitnessTrend(a, (openUtcMs: 40, price: 260.0),
        kind: PineWitnessDrawingKind.gannBox, gannMask: 0);
    const fan = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.gannFan, gannMask: (1 << 4) | (1 << 5));
    for (final scale in const [
      ChartPriceScale(50, 410, 420),
      ChartPriceScale(50, 410, 420, logarithmic: true, inverted: true),
    ]) {
      PineGannGeometry project(PineWitnessTrend object, List<int> source) =>
          PineWitnessDrawingProjection.project(
                  object, source, view, scale, canvas)!
              .gann!;
      double x(int i, List<int> source) => view.chartX(
          index: i, candleCount: source.length, plotWidth: canvas.width);

      final boxInside = Offset(
          (x(1, times) + x(3, times)) / 2, (scale.y(100) + scale.y(260)) / 2);
      final paintedBox = project(box, times);
      final outlineBox =
          project(box.copyWith(fill: PineWitnessFill.none), times);
      expect(paintedBox.hit(boxInside), isTrue);
      expect(outlineBox.hit(boxInside), isFalse);
      expect(outlineBox.hit(Offset(x(1, times), boxInside.dy)), isTrue);

      // Index 5 is four bars from the origin; calibrated 1x1 and 2x1
      // intersect this candle at raw 140 and 180, respectively.
      final fanInside = Offset(x(5, times), (scale.y(140) + scale.y(180)) / 2);
      final paintedFan = project(fan, times);
      final outlineFan =
          project(fan.copyWith(fill: PineWitnessFill.none), times);
      expect(paintedFan.hit(fanInside), isTrue);
      expect(outlineFan.hit(fanInside), isFalse);
      expect(paintedFan.hit(Offset(fanInside.dx, scale.y(120))), isFalse);
      final prefix = times.take(5).toList();
      expect(project(fan, prefix).hit(Offset(x(4, prefix) + 10, fanInside.dy)),
          isFalse);
    }
  });

  test('fan selection stops at revealed tape edges in both directions', () {
    const fan = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.gannFan,
        gannMask: 1 << 4,
        fill: PineWitnessFill.none);
    for (final scale in scales) {
      for (final (drawing, outside) in [
        (fan, 1.0),
        (fan.copyWith(first: b, last: a), -1.0),
      ]) {
        final gann = PineWitnessDrawingProjection.project(
                drawing, times, viewport, scale, plot)!
            .gann!;
        final endpoint = gann.paths.single.strokes.last.$2;
        expect(gann.hit(endpoint), isTrue);
        expect(gann.hit(endpoint.translate(outside, 0)), isFalse);
      }
    }
  });

  test(
      '1×1 hits its calibration point; fan clips every segment to the revealed tape',
      () {
    const fan = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.gannFan);
    for (final scale in scales) {
      final model = PineWitnessDrawingProjection.project(
          fan, times, viewport, scale, plot)!;
      final drawing = model.gann!;
      final last = viewport.chartX(
          index: times.length - 1,
          candleCount: times.length,
          plotWidth: plot.width);
      expect(drawing.paths, hasLength(9));
      final unit = drawing.paths.singleWhere((p) => p.label == '1×1');
      expect(unit.strokes.first.$1, model.first);
      expect(unit.strokes.last.$2.dx, last);
      expect(unit.strokes.last.$2.dy, closeTo(scale.y(150), 1e-9));
      final two = drawing.paths.singleWhere((p) => p.label == '2×1');
      expect(two.strokes.last.$2.dy, closeTo(scale.y(200), 1e-9));
      expect(
          drawing.paths.every((p) => p.strokes.every(
                (s) =>
                    s.$1.dx >= model.first.dx &&
                    s.$2.dx <= last &&
                    s.$1.dy >= 0 &&
                    s.$1.dy <= plot.height &&
                    s.$2.dy >= 0 &&
                    s.$2.dy <= plot.height,
              )),
          isTrue);
      expect(drawing.bands.expand((p) => p).every((p) => p.dx <= last), isTrue);
      final reversed = PineWitnessDrawingProjection.project(
              fan.copyWith(first: b, last: a, gannMask: 1 << 4),
              times,
              viewport,
              scale,
              plot)!
          .gann!;
      expect(reversed.paths.single.strokes.first.$1.dx,
          greaterThan(reversed.paths.single.strokes.last.$2.dx));
      expect(
          PineWitnessDrawingProjection.project(
              fan, times.take(3).toList(), viewport, scale, plot),
          isNull);
      expect(
          PineWitnessDrawingProjection.project(
              fan.copyWith(last: a), times, viewport, scale, plot),
          isNull);
    }
    final raw = PineDrawingShelfCodec.encode(
        scope, [fan.copyWith(gannMask: 1 << 4)], times);
    expect(PineDrawingShelfCodec.decode(scope, raw, times).single.gannMask,
        1 << 4);
    final tampered = jsonDecode(raw) as Map;
    (tampered['drawings'] as List).first['gannMask'] = 0;
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(tampered), times),
        throwsFormatException);
  });
}
