import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [1000, 8900, 17000, 17500, 33800, 45000, 64000];
  const view = ChartViewport(barWidth: 28, rightMarginBars: 2);
  const plot = Size(250, 200);
  const scale =
      ChartPriceScale(60, 230, 200, logarithmic: true, inverted: true);
  const a = (openUtcMs: 8900, price: 100.0);
  const b = (openUtcMs: 33800, price: 165.0);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  test(
      'Fan price target uses raw-price interpolation; time targets use candle index',
      () {
    const fan = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.fibSpeedFan,
        resistance: ChartResistanceSettings(
            levels: [.5], timeLevels: [.6], showTrendLine: false));
    final fanGeometry =
        PineFibResistanceGeometry.project(fan, times, view, scale, plot)!;
    final price = fanGeometry.strokes
        .singleWhere((s) => s.band == PineResistanceBand.price);
    final time = fanGeometry.strokes
        .singleWhere((s) => s.band == PineResistanceBand.time);
    ExpectPosition source() =>
        (x: 250 - (7 - 1 - .5 + 2) * 28, y: scale.y(100));
    final origin = source();
    expect(price.start, Offset(origin.x, origin.y));
    expect(time.start, price.start);
    final dy = price.end.dy - price.start.dy,
        dx = price.end.dx - price.start.dx;
    expect(dy / dx, closeTo((scale.y(132.5) - scale.y(100)) / (3 * 28), 1e-10));
    expect((time.end.dy - time.start.dy) / (time.end.dx - time.start.dx),
        closeTo((scale.y(165) - scale.y(100)) / (3 * 28 * .6), 1e-10));
    expect(
        fanGeometry.hit(Offset.lerp(price.start, price.end, .5)!, 2), isTrue);
    expect(fanGeometry.hit(Offset(fanGeometry.clip.right + 1, price.end.dy), 2),
        isFalse);
    expect(
        PineFibResistanceGeometry.project(
            fan, times.take(4).toList(), view, scale, plot),
        isNull);
  });

  test('each arc crosses the chord at its ratio with bounded displayed samples',
      () {
    const arc = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.fibSpeedArcs,
        resistance:
            ChartResistanceSettings(levels: [.5], showTrendLine: false));
    final shape =
        PineFibResistanceGeometry.project(arc, times, view, scale, plot)!;
    final center = Offset(250 - (7 - 4 - .5 + 2) * 28, scale.y(165));
    final original = Offset(250 - (7 - 1 - .5 + 2) * 28, scale.y(100));
    final intersection = (center + original) / 2;
    expect(shape.strokes, isNotEmpty);
    expect(shape.strokes.length, lessThanOrEqualTo(96));
    expect(
        shape.strokes
            .expand((s) => [s.start, s.end])
            .any((p) => (p - intersection).distance < 1e-8),
        isTrue);
    expect(shape.hit(intersection, 2), isTrue);
    expect(shape.hit(center, 2), isFalse);
  });

  test(
      'v1 stores individual level families and rejects invalid recipes or unseen anchors',
      () {
    const fan = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.fibSpeedFan,
        resistance: ChartResistanceSettings(
            levels: [.382], timeLevels: [.5], reverse: true));
    final raw = PineDrawingShelfCodec.encode(scope, [fan], times);
    final result = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(result.resistance.levels, [.382]);
    expect(result.resistance.timeLevels, [.5]);
    expect(result.resistance.reverse, isTrue);
    expect(result.first, a);
    expect(result.last, b);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final decoded = jsonDecode(raw) as Map;
    final row = (decoded['drawings'] as List).single as Map;
    final settings = row['resistance'] as Map;
    settings['circle'] = true;
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(decoded), times),
        throwsFormatException);
    settings['circle'] = false;
    settings['levels'] = [0.0];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(decoded), times),
        throwsFormatException);
  });
}

typedef ExpectPosition = ({double x, double y});
