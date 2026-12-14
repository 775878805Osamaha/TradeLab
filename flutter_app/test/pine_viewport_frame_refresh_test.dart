import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets('fresh OHLCV paints with a stable builder and unchanged scale',
      (tester) async {
    var candles = const <TradeCandle>[
      TradeCandle(10, 15, 8, 11, sourceVolume: 7),
      TradeCandle(11, 14, 9, 12, sourceVolume: 8),
    ];
    var builds = 0;
    Widget plot(ChartViewport viewport, ChartPriceScale scale, Size size) {
      builds++;
      return Text('volume: ${candles.last.sourceVolume}');
    }

    Future<void> render() => tester.pumpWidget(MaterialApp(
          home: PineViewportGesturePane(
            candles: candles,
            revealedOpenUtcMs: const [60000, 120000],
            plot: plot,
            witnessStyle: const PineViewportWitnessStyle(
              initialPrice: ChartPriceScale(8, 15, 200),
            ),
          ),
        ));
    await render();
    expect(find.text('volume: 8.0'), findsOneWidget);
    final baseline = builds;
    await render();
    expect(builds, baseline);

    candles = [
      candles.first,
      const TradeCandle(11, 14, 9, 13, sourceVolume: 9),
    ];
    await render();
    expect(find.text('volume: 8.0'), findsNothing);
    expect(find.text('volume: 9.0'), findsOneWidget);
    expect(builds, baseline + 1);
  });
}
