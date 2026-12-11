import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  testWidgets(
    'inertia preserves the drag but cannot resume after interruption',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      const initial = ChartViewport(
        barWidth: 12,
        scrollBars: 20,
        rightMarginBars: 2,
      );
      final candles = List<TradeCandle>.filled(
        320,
        const TradeCandle(125, 140, 110, 127),
      );
      late ChartViewport viewport;
      var revision = 0;

      Widget host({required bool visible}) => MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            height: 420,
            child: TickerMode(
              enabled: visible,
              child: PineViewportGesturePane(
                key: ValueKey(revision),
                initialViewport: initial,
                candles: candles,
                witnessStyle: const PineViewportWitnessStyle(fling: true),
                plot: (v, s, p) {
                  viewport = v;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );

      Future<void> flick() async {
        const points = [
          Offset(70, 140),
          Offset(104, 140),
          Offset(134, 140),
          Offset(169, 140),
          Offset(207, 140),
        ];
        final gesture = await tester.startGesture(
          points.first,
          timeStamp: const Duration(milliseconds: 9),
        );
        for (var i = 1; i < points.length; i++) {
          await gesture.moveTo(
            points[i],
            timeStamp: Duration(milliseconds: 9 * (i + 1)),
          );
          await tester.pump(const Duration(milliseconds: 9));
        }
        await gesture.up(timeStamp: const Duration(milliseconds: 46));
        await tester.pump();
        expect(viewport.scrollBars, greaterThan(initial.scrollBars));
      }

      await tester.pumpWidget(host(visible: true));
      await flick();
      final beforeVisible = viewport.scrollBars;
      await tester.pump(const Duration(milliseconds: 160));
      expect(viewport.scrollBars, greaterThan(beforeVisible));

      revision++;
      await tester.pumpWidget(host(visible: true));
      await flick();
      await tester.pumpWidget(host(visible: false));
      final beforeHidden = viewport;
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pumpWidget(host(visible: true));
      await tester.pump(const Duration(milliseconds: 80));
      expect(viewport, beforeHidden);

      revision++;
      await tester.pumpWidget(host(visible: true));
      await flick();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final beforeInactive = viewport;
      await tester.pump(const Duration(milliseconds: 180));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 80));
      expect(viewport, beforeInactive);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
