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
        final gesture = await tester.startGesture(points.first);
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

      // Test interruption before the held finger is lifted. In production
      // Android may cancel the stream, but the chart must not depend on it.
      revision++;
      await tester.pumpWidget(host(visible: true));
      final held = await tester.startGesture(const Offset(70, 140));
      await held.moveTo(const Offset(104, 140));
      await held.moveTo(const Offset(134, 140));
      await tester.pump();
      final beforePause = viewport;
      expect(beforePause.scrollBars, greaterThan(initial.scrollBars));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await held.moveTo(const Offset(169, 140));
      await tester.pump();
      expect(viewport, beforePause);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await held.moveTo(const Offset(207, 140));
      await held.up();
      await tester.pump(const Duration(milliseconds: 160));
      expect(viewport, beforePause);
      await flick(); // A new contact recovers ordinary panning.
      expect(viewport.scrollBars, greaterThan(beforePause.scrollBars));
      await tester.pumpWidget(const SizedBox.shrink());
      // Drain the DoubleTap recognizer’s countdown only after disposal.
      await tester.pump(const Duration(milliseconds: 320));
    },
  );

  testWidgets('a second contact before touch slop suppresses later fling',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const initial = ChartViewport(
      barWidth: 12, scrollBars: 20, rightMarginBars: 2,
    );
    late ChartViewport viewport;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400, height: 420,
          child: PineViewportGesturePane(
            initialViewport: initial,
            candles: List<TradeCandle>.filled(
              320, const TradeCandle(125, 140, 110, 127),
            ),
            witnessStyle: const PineViewportWitnessStyle(fling: true),
            plot: (v, _, __) {
              viewport = v;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ));
    final held = await tester.startGesture(const Offset(70, 140));
    final second = await tester.startGesture(const Offset(130, 140));
    await second.up(timeStamp: const Duration(milliseconds: 5));
    for (var i = 1; i <= 5; i++) {
      await held.moveTo(Offset(70 + i * 31.0, 140),
          timeStamp: Duration(milliseconds: 10 * i + 5));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await held.up(timeStamp: const Duration(milliseconds: 56));
    await tester.pump();
    expect(viewport.scrollBars, greaterThan(initial.scrollBars));
    final released = viewport;
    await tester.pump(const Duration(milliseconds: 160));
    expect(viewport, released);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 320));
  });

  for (final direction in const [-1.0, 1.0]) {
    testWidgets(
      'fling stops scheduling once the $direction chart edge clamps',
      (tester) async {
        final binding = tester.binding;
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        const width = 400.0;
        const count = 320;
        const plotWidth = width - PineViewportGesturePane.priceWidth;
        final candles = List<TradeCandle>.filled(
          count,
          const TradeCandle(125, 140, 110, 127),
        );
        final edge = const ChartViewport(barWidth: 12, rightMarginBars: 2).pan(
          deltaX: direction * 1000000,
          plotWidth: plotWidth,
          candleCount: count,
        );
        final initial = edge.pan(
          deltaX: -direction * 120,
          plotWidth: plotWidth,
          candleCount: count,
        );
        late ChartViewport viewport;
        await tester.pumpWidget(
          MaterialApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 420,
                child: PineViewportGesturePane(
                  initialViewport: initial,
                  candles: candles,
                  witnessStyle: const PineViewportWitnessStyle(fling: true),
                  plot: (v, crosshair, padding) {
                    viewport = v;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        );

        Future<void> flick() async {
          final gesture = await tester.startGesture(const Offset(170, 140));
          for (var i = 1; i <= 4; i++) {
            final point = Offset(170 + direction * 24 * i, 140);
            await gesture.moveTo(
              point,
              timeStamp: Duration(milliseconds: 9 * i),
            );
            await tester.pump(const Duration(milliseconds: 9));
          }
          await gesture.up(timeStamp: const Duration(milliseconds: 40));
          await tester.pump();
        }

        await flick();
        expect(viewport, isNot(edge));
        for (var i = 0; i < 12 && viewport != edge; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(viewport, edge);
        await tester.pump(const Duration(milliseconds: 16));
        expect(binding.hasScheduledFrame, isFalse);
        // Swiping farther at the same bound leaves no inertial work to start.
        await flick();
        expect(viewport, edge);
        expect(binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        // Dispose first, then drain Flutter's double-tap gesture timer.
        // Neither edge assertion is delayed to wait for inertia to settle.
        await tester.pump(const Duration(milliseconds: 320));
      },
    );
  }
}
