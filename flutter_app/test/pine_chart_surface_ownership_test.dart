import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets('touch slop does not move a gesture into another chart surface',
      (tester) async {
    const initial = ChartViewport(barWidth: 12, rightMarginBars: 2);
    const bounds = ChartPriceScale(90, 180, 398);
    final candles = List<TradeCandle>.filled(
        120, const TradeCandle(125, 140, 110, 127));
    late ChartViewport viewport;
    late ChartPriceScale price;
    late Size plot;
    var rev = 0;
    Future<void> reset() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 420,
              child: PineViewportGesturePane(
                key: ValueKey(rev++),
                initialViewport: initial,
                candles: candles,
                witnessStyle:
                    const PineViewportWitnessStyle(initialPrice: bounds),
                plot: (nextViewport, nextPrice, nextPlot) {
                  viewport = nextViewport;
                  price = nextPrice;
                  plot = nextPlot;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ));
    }

    Future<void> drag(List<Offset> positions) async {
      final gesture = await tester.startGesture(positions.first);
      for (final point in positions.skip(1)) {
        await gesture.moveTo(point);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
    }

    await reset();
    final x = plot.width, y = plot.height;
    await drag([
      Offset(x - 4, 170),
      Offset(x + 25, 172),
      Offset(x + 40, 180),
      Offset(x + 46, 189),
    ]);
    expect(price.minimum, 90);
    expect(price.maximum, 180);
    expect(viewport.barWidth, initial.barWidth);
    expect(viewport.scrollBars, greaterThan(0));

    await reset();
    await drag([
      Offset(x + 4, 150),
      Offset(x - 26, 154),
      Offset(x - 38, 172),
      Offset(x - 48, 184),
    ]);
    expect(price.maximum - price.minimum, greaterThan(90));
    expect(price.price(150), closeTo(bounds.price(150), 1e-8));
    expect(viewport, initial);

    await reset();
    await drag([
      Offset(140, y + 4),
      Offset(145, y - 24),
      Offset(153, y - 41),
      Offset(163, y - 48),
    ]);
    expect(viewport.barWidth, greaterThan(initial.barWidth));
    expect((price.minimum, price.maximum), (90.0, 180.0));

    await reset();
    await drag([
      Offset(170, y - 30),
      Offset(174, y + 6),
      Offset(180, y + 12),
      Offset(184, y + 18),
    ]);
    expect(viewport, initial);
    expect(price.maximum, greaterThan(180));
    expect(price.maximum - price.minimum, closeTo(90, 1e-8));
  });
}
