import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets(
    'historical pan fills the plot and taps fit price without moving time',
    (tester) async {
      const plotHostWidth = 360.0;
      final candles = List.generate(
        120,
        (i) => TradeCandle(100 + i / 2, 104 + i / 2, 96 + i / 2, 101 + i / 2),
      );
      late ChartViewport viewport;
      late ChartPriceScale scale;
      late Size plot;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: plotHostWidth,
              height: 400,
              child: PineViewportGesturePane(
                candles: candles,
                witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true,
                  fitPriceLabels: true,
                ),
                plot: (v, s, p) {
                  viewport = v;
                  scale = s;
                  plot = p;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 9; i++) {
        final pan = await tester.startGesture(const Offset(27, 190));
        await pan.moveBy(const Offset(33, 0));
        await pan.moveBy(const Offset(160, 0));
        await pan.up();
        await tester.pump(const Duration(milliseconds: 350));
      }
      double oldestX() => viewport.chartX(
        index: 0,
        candleCount: candles.length,
        plotWidth: plot.width,
      );
      expect(oldestX(), closeTo(viewport.barWidth / 2, 1e-8));
      final anchored = viewport;
      final fitted = scale;
      final priceAxis = Offset(plot.width + 20, 100);
      final ruler = await tester.startGesture(priceAxis);
      await ruler.moveBy(const Offset(0, 25));
      await ruler.moveBy(const Offset(0, 40));
      await ruler.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(scale, isNot(fitted), reason: 'one finger can adjust price range');

      await tester.tapAt(priceAxis);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(priceAxis);
      await tester.pumpAndSettle();
      expect(scale, fitted);
      expect(
        viewport,
        anchored,
        reason: 'price fit cannot jump to the latest bar',
      );
    },
  );
}
