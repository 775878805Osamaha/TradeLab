import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  final first = DateTime.utc(2026, 12, 10, 17, 15).millisecondsSinceEpoch;
  final times = List<int>.generate(61, (i) => first + i * 300000);
  test('calendar grid selects UTC labels and preserves candle geometry', () {
    for (final scroll in [0.0, 3.7]) {
      final viewport = ChartViewport(barWidth: 14.5, scrollBars: scroll);
      final ticks = PineWitnessCalendarGrid.time(viewport, 887, times);
      expect(ticks, isNotEmpty);
      expect(ticks.every((tick) => times[tick.index] % 1800000 == 0), isTrue);
      expect(
        ticks.every(
          (tick) =>
              tick.x ==
              viewport.chartX(
                index: tick.index,
                plotWidth: 887,
                candleCount: 61,
              ),
        ),
        isTrue,
      );
    }
  });

  test(
    'calibrated lattice applies in absolute linear price coordinates only',
    () {
      const scale = ChartPriceScale(47150, 47795, 826);
      final ticks = PineWitnessCalendarGrid.price(scale, 826);
      expect(ticks.length, greaterThan(20));
      expect(ticks[1].price - ticks[0].price, 25);
      expect(ticks.every((tick) => tick.y == scale.y(tick.price)), isTrue);
      expect(
        PineWitnessCalendarGrid.price(
          const ChartPriceScale(10, 100, 826, logarithmic: true),
          826,
        ),
        isEmpty,
      );
    },
  );
}
