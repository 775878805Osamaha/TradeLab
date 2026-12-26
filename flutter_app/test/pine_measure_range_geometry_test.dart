import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(200, 180);
  const viewport = ChartViewport(barWidth: 18);
  const times = [0, 60000, 3660000, 4080000];
  const low = (openUtcMs: 60000, price: 100.0);
  const high = (openUtcMs: 60000, price: 150.0);
  const later = (openUtcMs: 4080000, price: 100.0);
  const price =
      PineWitnessTrend(low, high, kind: PineWitnessDrawingKind.priceRange);
  const time =
      PineWitnessTrend(later, low, kind: PineWitnessDrawingKind.timeRange);

  test('range labels use signed raw market prices and irregular UTC durations',
      () {
    final change = price.measurement(times)!;
    expect(change.delta, 50);
    expect(change.percent, 50);
    expect(price.rangeLabel(times, arabic: false), 'Δ +50.0000 (+50.00%)');
    final elapsed = time.measurement(times)!;
    expect(elapsed.bars, -2);
    expect(elapsed.milliseconds, -4020000);
    expect(time.rangeLabel(times, arabic: false), '-2 bars · -67.0 min');
    expect(time.rangeLabel(times, arabic: true), '-2 شمعة · -67.0 د');
    expect(time.rangeLabel(times.take(3).toList(), arabic: false), isNull);
    expect(PineWitnessTrend.hasArea(time.kind, low, high), isFalse);
    expect(PineWitnessTrend.hasArea(price.kind, later, low), isFalse);
  });

  test(
      'both arrow directions use the active axis without altering source anchors',
      () {
    final normal = PineWitnessDrawingProjection.project(
        price, times, viewport, const ChartPriceScale(80, 160, 180), plot)!;
    final inverse = PineWitnessDrawingProjection.project(
      price,
      times,
      viewport,
      const ChartPriceScale(80, 160, 180, logarithmic: true, inverted: true),
      plot,
    )!;
    expect(normal.rangeArrow(price.kind).$2.dy, lessThan(normal.first.dy));
    expect(inverse.rangeArrow(price.kind).$2.dy, greaterThan(inverse.first.dy));
    expect(inverse.rangeBounds(price.kind).width, 24);
    expect(price.measurement(times)!.delta, 50);

    final reverse = PineWitnessDrawingProjection.project(
        time, times, viewport, const ChartPriceScale(80, 160, 180), plot)!;
    expect(reverse.rangeArrow(time.kind).$2.dx, lessThan(reverse.first.dx));
    expect(reverse.rangeBounds(time.kind).height, 24);
    final inside = reverse.rangeBounds(time.kind).topCenter.translate(0, 6);
    expect(reverse.hitRange(time.kind, inside, true), isTrue);
    expect(reverse.hitRange(time.kind, inside, false), isFalse);
    expect(
        PineWitnessDrawingProjection.project(time, times.take(3).toList(),
            viewport, const ChartPriceScale(80, 160, 180), plot),
        isNull);
  });
}
