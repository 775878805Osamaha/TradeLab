import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [1000, 2000, 9000, 9200, 15000, 19000];
  const chart = ChartViewport(barWidth: 24, rightMarginBars: 2);
  const plot = Size(240, 160);
  const scale =
      ChartPriceScale(80, 230, 160, logarithmic: true, inverted: true);
  const source = (openUtcMs: 15000, price: 126.25);
  const target = (slots: 2, price: 151.125);
  const line = PineWitnessTrend(source, source,
      kind: PineWitnessDrawingKind.positionScenario, scenarioTarget: target);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  test(
      'the manual target uses exact slots and original price, not a forecast bar',
      () {
    final projected =
        PinePositionScenario.project(line, times, chart, scale, plot)!;
    final expectedX = 240 - (6 - 4 - .5 + 2) * 24;
    expect(projected.source, Offset(expectedX, scale.y(source.price)));
    expect(projected.destination,
        Offset(expectedX + 2 * 24, scale.y(target.price)));
    expect(
        PineWitnessTrend.pick(projected.destination, times, chart, scale, plot),
        isNull);
    final picked = PinePositionScenario.pick(
        source, projected.destination, times, chart, scale, plot)!;
    expect(picked.slots, target.slots);
    expect(picked.price, closeTo(target.price, .00001));
    expect(
        projected.hit(
            Offset.lerp(projected.source, projected.destination, .5)!, 2),
        isTrue);
    expect(
        PinePositionScenario.project(
            line, times.take(4).toList(), chart, scale, plot),
        isNull);
    expect(
        PinePositionScenario.project(
            line, times.take(5).toList(), chart, scale, plot),
        isNotNull);
    final shifted =
        line.translated(times, scale, barDelta: -1, verticalPixels: 7)!;
    expect(shifted.first.openUtcMs, 9200);
    expect(shifted.scenarioTarget!.slots, 2);
    expect(scale.y(shifted.scenarioTarget!.price),
        closeTo(scale.y(target.price) + 7, .00001));
  });

  test(
      'v1 persists a bounded manual recipe, refuses fake market target anchors and absent sources',
      () {
    final raw = PineDrawingShelfCodec.encode(scope, [line], times);
    final stored =
        PineDrawingShelfCodec.decode(scope, raw, times.take(5).toList()).single;
    expect(stored.first, source);
    expect(stored.last, source);
    expect(stored.scenarioTarget, target);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final json = jsonDecode(raw) as Map;
    final item = (json['drawings'] as List).single as Map;
    item['scenarioTarget'] = [513, 151.125];
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    item['scenarioTarget'] = [2, 151.125];
    item['last'] = [19000, 151.125];
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    item['kind'] = 'trend';
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
  });
}
