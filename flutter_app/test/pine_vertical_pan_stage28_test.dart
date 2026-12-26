import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets(
    'vertical plot drag locks horizontal pan and clears at Replay seek',
    (tester) async {
      final bars = List.generate(90, (_) => const TradeCandle(90, 100, 80, 95));
      late ChartViewport viewport;
      late ChartPriceScale prices;
      Widget pane(int length) => MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 520,
            height: 300,
            child: PineViewportGesturePane(
              candles: bars.take(length).toList(),
              revealedOpenUtcMs: List.generate(length, (i) => 1000 + i * 60000),
              plot: (v, scale, _) {
                viewport = v;
                prices = scale;
                return const ColoredBox(color: Colors.black);
              },
            ),
          ),
        ),
      );
      await tester.pumpWidget(pane(90));
      final old = viewport;
      final oldPrice = prices;
      final originalY = prices.y(90);
      final gesture = await tester.startGesture(const Offset(200, 100));
      await gesture.moveBy(const Offset(2, 28));
      await tester.pump();
      final anchoredY = prices.y(90);
      await gesture.moveBy(const Offset(42, 33)); // stays on the vertical lock
      await tester.pump();
      expect(viewport, old);
      expect(prices.y(90), closeTo(anchoredY + 33, 1e-8));
      expect(prices.y(90), greaterThan(originalY));
      expect(
        prices.maximum - prices.minimum,
        closeTo(oldPrice.maximum - oldPrice.minimum, 1e-8),
      );
      debugPrint(
        'stage28 vertical drag: y=$originalY -> ${prices.y(90)}; scroll=${viewport.scrollBars}',
      );
      // A shorter causal prefix resets the entire selection/gesture, including
      // an in-flight pointer that belonged to the older frame.
      await tester.pumpWidget(pane(60));
      await gesture.moveBy(const Offset(20, 26));
      await tester.pump();
      expect(viewport, old);
      expect(prices.y(90), closeTo(originalY, 1e-8));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 350));
    },
  );
}
