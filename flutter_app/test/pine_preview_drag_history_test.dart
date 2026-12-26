import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets('a real zoom-out pinch to older bars admits one history page',
      (tester) async {
    var requests = 0;
    late ChartViewport view;
    final all = List.generate(384, (i) =>
        TradeCandle(120 + i / 10, 140 + i / 10, 90 + i / 10, 110 + i / 10));
    var begin = 128;
    Future<void> mount() => tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 360,
          height: 400,
          child: PineViewportGesturePane(
            initialViewport: const ChartViewport(
              barWidth: 10, scrollBars: 220, rightMarginBars: 2,
            ),
            seriesIdentity: 'pinch verified history',
            candles: all.sublist(begin, begin + 256),
            revealedOpenUtcMs: List.generate(256, (i) => (begin + i) * 300000),
            witnessStyle: const PineViewportWitnessStyle(
              reserveCompactLegend: true,
            ),
            onRequestOlderHistory: () => requests++,
            plot: (current, _, __) {
              view = current;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ));
    await mount();
    final left = await tester.startGesture(const Offset(66, 170), pointer: 1);
    final right = await tester.startGesture(const Offset(244, 170), pointer: 2);
    expect(requests, 0, reason: 'contacts alone cannot trigger a request');
    for (var i = 0; i < 7; i++) {
      await left.moveBy(const Offset(9, 0));
      await right.moveBy(const Offset(-9, 0));
      await tester.pump();
    }
    expect(view.barWidth, lessThan(10));
    expect(requests, 1);
    await left.moveBy(const Offset(4, 0));
    await right.moveBy(const Offset(-4, 0));
    await tester.pump();
    expect(requests, 1, reason: 'same gesture cannot duplicate a page request');

    final beforePage = view;
    final sharedX = view.chartX(index: 0, candleCount: 256, plotWidth: 296);
    begin = 0;
    await mount();
    expect(view.barWidth, beforePage.barWidth);
    expect(view.chartX(index: 128, candleCount: 256, plotWidth: 296),
        closeTo(sharedX, 1e-9), reason: 'prepend cannot move a shared candle');
    for (var i = 0; i < 4; i++) {
      await left.moveBy(const Offset(-8, 0));
      await right.moveBy(const Offset(8, 0));
      await tester.pump();
    }
    expect(view.barWidth, greaterThan(beforePage.barWidth),
        reason: 'same held fingers can continue zoom after verified overlap');
    expect(requests, 1);
    await right.up();
    await left.up();
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('horizontal wheel edge requests once; backing away re-arms',
      (tester) async {
    var requests = 0;
    var cancellations = 0;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 360,
          height: 400,
          child: PineViewportGesturePane(
            initialViewport: const ChartViewport(
                barWidth: 10, scrollBars: 214, rightMarginBars: 2),
            candles: List.filled(256, const TradeCandle(120, 140, 90, 110)),
            revealedOpenUtcMs: List.generate(256, (i) => i * 300000),
            witnessStyle: const PineViewportWitnessStyle(reserveCompactLegend: true),
            onRequestOlderHistory: () => requests++,
            onCancelOlderHistory: () => cancellations++,
            plot: (_, __, ___) => const SizedBox.expand(),
          ),
        ),
      ),
    ));
    Future<void> scroll(Offset delta, {Offset at = const Offset(140, 180)}) async {
      tester.binding.handlePointerEvent(PointerScrollEvent(
        position: at, scrollDelta: delta, kind: PointerDeviceKind.mouse,
      ));
      await tester.pump();
    }

    await scroll(const Offset(-180, 0), at: const Offset(140, 390));
    expect(requests, 0, reason: 'timeline-ruler zoom cannot start a fetch');
    await scroll(const Offset(-640, 0));
    expect(requests, 1);
    await scroll(const Offset(-65, 0));
    await scroll(const Offset(-65, 0));
    expect(requests, 1, reason: 'repeated notches cannot queue duplicate work');
    await scroll(const Offset(640, 0));
    expect(cancellations, 1);
    await scroll(const Offset(-640, 0));
    expect(requests, 2, reason: 'a deliberate second approach may retry');

    Future<void> resetPlot() async {
      await tester.tapAt(const Offset(140, 180));
      await tester.pump(const Duration(milliseconds: 45));
      await tester.tapAt(const Offset(140, 180));
      await tester.pump(const Duration(milliseconds: 320));
    }
    await resetPlot();
    expect(cancellations, 2, reason: 'reset retires the still pending page');
    await resetPlot();
    expect(cancellations, 2, reason: 'no page means nothing to cancel twice');
    await scroll(const Offset(-640, 0));
    expect(requests, 3, reason: 'a fresh approach can request after reset');
  });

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
