import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('time ruler ticks stay glued to real candles across pan and zoom', () {
    const count = 95;
    for (final width in [260.0, 565.0, 896.0]) {
      for (final zoom in [6.0, 9.5, 19.0, 33.0]) {
        List<({int index, double x})> ticks(double offset) {
          final viewport = ChartViewport(barWidth: zoom, scrollBars: offset);
          final ticks = PineWitnessTicks.time(viewport, width, count);
          for (var i = 0; i < ticks.length; i++) {
            final tick = ticks[i];
            expect(tick.index, inInclusiveRange(0, count - 1));
            expect(
              tick.x,
              viewport.chartX(
                index: tick.index,
                plotWidth: width,
                candleCount: count,
              ),
            );
            if (i > 0)
              expect(tick.x - ticks[i - 1].x, greaterThanOrEqualTo(64));
          }
          return ticks;
        }

        final a = ticks(0);
        final b = ticks(0.25);
        expect(a, isNotEmpty);
        final old = {for (final tick in a) tick.index: tick.x};
        for (final tick in b.where((t) => old.containsKey(t.index))) {
          expect((tick.x - old[tick.index]!).abs(), closeTo(0.25 * zoom, 1e-8));
        }
      }
    }
    expect(PineWitnessTicks.time(const ChartViewport(), 40, count), isEmpty);
    expect(PineWitnessTicks.time(const ChartViewport(), 500, 0), isEmpty);
  });

  test('price ruler uses stable round, nonoverlapping domain ticks', () {
    final a = PineWitnessTicks.price(const ChartPriceScale(90, 110, 140), 140);
    final b = PineWitnessTicks.price(const ChartPriceScale(91, 111, 140), 140);
    expect(a.map((t) => t.price), [95, 100, 105]);
    expect(b.map((t) => t.price), [95, 100, 105, 110]);
    expect(b[1].y - a[1].y, closeTo(7, 1e-9));
    final narrow = PineWitnessTicks.price(
      const ChartPriceScale(0.000014, 0.000029, 140),
      140,
    );
    expect(narrow, isNotEmpty);
    expect(narrow.every((t) => t.digits == 6), isTrue);
    expect(
      PineWitnessTicks.price(
        const ChartPriceScale(90, 110, 140, logarithmic: true),
        140,
      ),
      isEmpty,
    );
  });
}
