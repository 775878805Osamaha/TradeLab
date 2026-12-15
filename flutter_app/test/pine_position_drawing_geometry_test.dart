import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(230, 160);
  const viewport = ChartViewport(barWidth: 18);
  const times = [0, 60000, 120000, 360000, 420000, 480000];
  const entry = (openUtcMs: 60000, price: 100.0);
  const long = PineWitnessTrend(entry, (openUtcMs: 120000, price: 90),
      kind: PineWitnessDrawingKind.longPosition,
      channelAnchor: (openUtcMs: 360000, price: 130));
  const short = PineWitnessTrend(entry, (openUtcMs: 120000, price: 110),
      kind: PineWitnessDrawingKind.shortPosition,
      channelAnchor: (openUtcMs: 360000, price: 70));
  test(
      'signed raw distances and independent handle geometry under log inversion',
      () {
    for (final (line, bullish) in [(long, true), (short, false)]) {
      for (final inverted in [false, true]) {
        final scale = ChartPriceScale(40, 160, 160,
            logarithmic: true, inverted: inverted);
        final shape = PineWitnessDrawingProjection.project(
                line, times, viewport, scale, plot)!
            .position!;
        final ruler = shape.distances;
        expect(ruler.risk, 10);
        expect(ruler.reward, 30);
        expect(ruler.rewardRisk, 3);
        expect(scale.price(shape.entry.dy), closeTo(100, 1e-8));
        expect(scale.price(shape.stop.dy), closeTo(bullish ? 90 : 110, 1e-8));
        expect(scale.price(shape.target.dy), closeTo(bullish ? 130 : 70, 1e-8));
        expect(shape.reward.center.dy < shape.entry.dy, bullish != inverted);
        expect(shape.risk.center.dy < shape.entry.dy, bullish == inverted);
        expect(shape.hit(shape.risk.center, fill: true), isTrue);
        expect(shape.hit(shape.reward.center, fill: true), isTrue);
        expect(shape.hit(shape.reward.center, fill: false), isFalse);
        expect(shape.hit(shape.target, fill: false), isTrue);
      }
    }
  });
  test(
      'malformed, coincident or unrevealed anchors fail without fabricating a zone',
      () {
    const scale = ChartPriceScale(40, 160, 160);
    for (final invalid in [
      long.copyWith(last: (openUtcMs: 120000, price: 100)),
      long.copyWith(channelAnchor: (openUtcMs: 360000, price: 80)),
      short.copyWith(last: (openUtcMs: 120000, price: 82)),
      long.copyWith(
          last: (openUtcMs: 60000, price: 90),
          channelAnchor: (openUtcMs: 60000, price: 130)),
    ]) {
      expect(
          PineWitnessDrawingProjection.project(
              invalid, times, viewport, scale, plot),
          isNull);
      expect(
          () => PineDrawingShelfCodec.encode(
              (symbol: 'BTCUSDT', timeframe: '5m'), [invalid], times),
          throwsFormatException);
    }
    expect(
        PineWitnessDrawingProjection.project(
            long, times.take(3).toList(), viewport, scale, plot),
        isNull);
    expect(PinePositionDistances.validate(long.kind, 0, -1, 2)!.rewardRisk, 2);
    expect(
        PineWitnessDrawingProjection.project(
            long.copyWith(last: (openUtcMs: 120000, price: -1)),
            times,
            viewport,
            const ChartPriceScale(40, 160, 160, logarithmic: true),
            plot),
        isNull);
  });
}
