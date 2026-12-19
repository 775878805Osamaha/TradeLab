import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [1000, 2300, 8000, 9000, 17000, 25000];
  const view = ChartViewport(barWidth: 28, rightMarginBars: 1);
  const plot = Size(220, 160);
  const scale = ChartPriceScale(1, 190, 160);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  final samples = <PineFreehandSample>[
    (anchor: (openUtcMs: 2300, price: 83), fraction: .25),
    (anchor: (openUtcMs: 17000, price: 140), fraction: -.25),
    (anchor: (openUtcMs: 8000, price: 110), fraction: .15),
  ];

  test(
      'original pointer fractions, market time, clipped reveal and exact raw inverse drag',
      () {
    final geometry =
        PineFreehandGeometry.project(samples, times, view, scale, plot)!;
    expect(geometry.points.first.dx,
        closeTo(220 - (6 - 1 - .5 + 1 - .25) * 28, .000001));
    expect(geometry.points.first.dy, scale.y(83));
    expect(
        PineFreehandGeometry.pick(
            geometry.points.first, times, view, scale, plot),
        (anchor: samples.first.anchor, fraction: .25));
    expect(
        PineFreehandGeometry.pick(
            const Offset(215, 75), times, view, scale, plot),
        isNull);
    expect(geometry.hit(geometry.points[1], 12), isTrue);
    expect(geometry.hit(const Offset(215, 75), 12), isFalse);
    // The latest sample is the middle vertex; neither endpoint alone suffices.
    expect(
        PineFreehandGeometry.project(
            samples, times.take(4).toList(), view, scale, plot),
        isNull);
    const logarithmic =
        ChartPriceScale(1, 190, 160, logarithmic: true, inverted: true);
    final moved =
        PineFreehandGeometry.moved(samples, times, logarithmic, .65, 9)!;
    final a =
        PineFreehandGeometry.project(samples, times, view, logarithmic, plot)!;
    final b =
        PineFreehandGeometry.project(moved, times, view, logarithmic, plot)!;
    for (var i = 0; i < samples.length; i++) {
      expect(b.points[i].dx - a.points[i].dx, closeTo(.65 * 28, .000001));
      expect(b.points[i].dy - a.points[i].dy, closeTo(9, .000001));
    }
    expect(
        PineFreehandGeometry.moved(samples, times, logarithmic, 6, 0), isNull);
  });

  test(
      'bounded v1 codec round trips sample chronology and rejects crafted contents',
      () {
    final stroke = PineWitnessTrend(samples.first.anchor, samples.last.anchor,
        kind: PineWitnessDrawingKind.highlighter, freehandSamples: samples);
    final raw = PineDrawingShelfCodec.encode(scope, [stroke], times);
    final loaded = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(loaded.freehandSamples, samples);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final record = jsonDecode(raw) as Map;
    final row = (record['drawings'] as List).single as Map;
    final valid = row['strokePoints'] as List;
    row['strokePoints'] =
        List.filled(PineFreehandGeometry.maxSamples + 1, valid.first);
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(record), times),
        throwsFormatException);
    row['strokePoints'] = [
      valid[0],
      [17000, 140, .51],
      valid[2]
    ];
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(record), times),
        throwsFormatException);
    row['strokePoints'] = valid;
    row['kind'] = 'trend';
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(record), times),
        throwsFormatException);
  });

  testWidgets(
      'highlighter paints one translucent application at a self-intersection',
      (tester) async {
    PineFreehandSample pick(double x, double y) =>
        PineFreehandGeometry.pick(Offset(x, y), times, view, scale, plot)!;
    final stroke = PineFreehandGeometry.project(
        [pick(52, 40), pick(132, 120), pick(132, 40), pick(52, 120)],
        times,
        view,
        scale,
        plot)!;
    final pixels = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      stroke.paint(ui.Canvas(recorder), const Color(0xffffaa00),
          PineWitnessDrawingKind.highlighter, 2);
      final picture = recorder.endRecording();
      final image = await picture.toImage(220, 160);
      try {
        return (await image.toByteData())!;
      } finally {
        image.dispose();
        picture.dispose();
      }
    });
    int alpha(int x, int y) => pixels!.getUint8((y * 220 + x) * 4 + 3);
    expect(alpha(92, 80), 76);
    expect(alpha(72, 60), 76);
    expect(alpha(92, 65), 0);
  });
}
