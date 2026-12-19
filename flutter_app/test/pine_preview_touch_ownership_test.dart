import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const initial = ChartViewport(
    barWidth: 12,
    scrollBars: 40,
    rightMarginBars: 2,
  );
  final bars = List<TradeCandle>.filled(
    320,
    const TradeCandle(125, 140, 110, 127),
  );
  late ChartViewport viewport;
  late ChartPriceScale scale;
  late double plotWidth;

  Future<void> scene(WidgetTester tester, {double width = 500}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 330,
              child: PineViewportGesturePane(
                initialViewport: initial,
                candles: bars,
                witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true,
                  fling: true,
                ),
                plot: (v, s, size) {
                  viewport = v;
                  scale = s;
                  plotWidth = size.width;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );

  Future<void> step(
    WidgetTester tester,
    TestGesture pointer,
    Offset delta,
  ) async {
    await pointer.moveBy(delta);
    await tester.pump();
  }

  for (final axis in ['price', 'time']) {
    testWidgets(
      'a $axis ruler cannot become a pinch when another finger joins',
      (tester) async {
        await scene(tester);
        final original = (viewport, scale);
        final first = await tester.startGesture(
          axis == 'price' ? const Offset(465, 90) : const Offset(230, 320),
        );
        final shift =
            axis == 'price' ? const Offset(0, 30) : const Offset(30, 0);
        await step(tester, first, shift);
        await step(tester, first, shift);
        final before = (viewport, scale);
        expect(axis == 'price' ? scale != original.$2 : viewport != original.$1,
            isTrue,
            reason: 'a deliberate single-finger ruler drag works');

        final second = await tester.startGesture(const Offset(100, 80));
        for (var i = 0; i < 4; i++) {
          await step(tester, second, const Offset(-16, 14));
          await step(tester, first, const Offset(-17, -20));
        }
        expect((viewport, scale), before);
        await second.up();
        await step(tester, first, const Offset(-35, -30));
        expect((viewport, scale), before);
        await first.up();
        await tester.pump(const Duration(milliseconds: 350));

        final fresh = await tester.startGesture(const Offset(180, 160));
        await step(tester, fresh, const Offset(30, 0));
        await step(tester, fresh, const Offset(30, 0));
        expect(viewport.scrollBars, greaterThan(before.$1.scrollBars));
        await fresh.up();
        await tester.pumpAndSettle(const Duration(milliseconds: 360));
      },
    );
  }

  testWidgets('resize retires a held Preview gesture without losing the view', (
    tester,
  ) async {
    await scene(tester);
    final contact = await tester.startGesture(const Offset(140, 140));
    await step(tester, contact, const Offset(35, 0));
    await step(tester, contact, const Offset(35, 0));
    final before = viewport;
    expect(before.scrollBars, greaterThan(initial.scrollBars));
    double centerAnchor() =>
        (plotWidth / 2 -
            viewport.chartX(
                index: 0, candleCount: bars.length, plotWidth: plotWidth)) /
        viewport.barWidth;
    final oldCenter = centerAnchor();
    await scene(tester, width: 350);
    final resized = viewport;
    expect(resized.barWidth, before.barWidth);
    expect(resized.rightMarginBars, before.rightMarginBars);
    expect(centerAnchor(), closeTo(oldCenter, 1e-9));
    await step(tester, contact, const Offset(35, 0));
    await contact.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(viewport, resized,
        reason: 'the stale contact and its inertia are retired');

    final fresh = await tester.startGesture(const Offset(140, 140));
    await step(tester, fresh, const Offset(35, 0));
    await step(tester, fresh, const Offset(35, 0));
    expect(viewport.scrollBars, greaterThan(resized.scrollBars));
    await fresh.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 360));
  });
}
