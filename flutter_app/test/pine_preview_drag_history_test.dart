import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets(
    'reaching older history requests one page and overlapping rows stay anchored',
    (tester) async {
      const step = 300000;
      final all = List.generate(
        384,
        (i) => TradeCandle(100 + i / 2, 104 + i / 2, 96 + i / 2, 101 + i / 2),
      );
      var begin = 128;
      var requests = 0, cancellations = 0;
      late ChartViewport observed;
      late Size plot;
      Future<void> mount() => tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              height: 400,
              child: PineViewportGesturePane(
                seriesIdentity: 'market fixture',
                initialViewport: const ChartViewport(
                  barWidth: 10,
                  scrollBars: 214,
                  rightMarginBars: 2,
                ),
                candles: all.sublist(begin, begin + 256),
                revealedOpenUtcMs: List.generate(
                  256,
                  (i) => (begin + i) * step,
                ),
                witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true,
                ),
                onRequestOlderHistory: () => requests++,
                onCancelOlderHistory: () => cancellations++,
                plot: (v, _, p) {
                  observed = v;
                  plot = p;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await mount();
      await tester.pump(const Duration(seconds: 1));
      expect(requests, 0, reason: 'layout and idle frames never fetch');
      final pan = await tester.startGesture(const Offset(20, 160));
      await pan.moveBy(const Offset(25, 0));
      await pan.moveBy(const Offset(140, 0));
      await pan.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(requests, 1);
      final oldX = observed.chartX(
        index: 0,
        candleCount: 256,
        plotWidth: plot.width,
      );
      begin = 0;
      await mount();
      final newX = observed.chartX(
        index: 128,
        candleCount: 256,
        plotWidth: plot.width,
      );
      expect(newX, closeTo(oldX, 1e-8));
      final scroll = observed.scrollBars;
      await pan.moveBy(const Offset(10, 0));
      await pan.up();
      await tester.pumpAndSettle();
      expect(
        observed.scrollBars,
        greaterThan(scroll),
        reason: 'the same finger remains in control after verified overlap',
      );
      expect(
        requests,
        1,
        reason: 'the new oldest edge is outside the current view',
      );
      expect(cancellations, 0);
    },
  );
}
