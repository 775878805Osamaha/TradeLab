import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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
  final candles = List.filled(320, const TradeCandle(125, 140, 110, 127));
  late ChartViewport view;
  late ChartPriceScale price;
  (double, double, double) domain(ChartPriceScale scale) =>
      (scale.minimum, scale.maximum, scale.height);

  Future<void> mount(WidgetTester tester, [String language = 'en',
      PineViewportWitnessStyle style =
        const PineViewportWitnessStyle(reserveCompactLegend: true)]) =>
      tester.pumpWidget(MaterialApp(
        locale: Locale(language),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en'), Locale('ar')],
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 500,
            height: 330,
            child: PineViewportGesturePane(
              initialViewport: initial,
              candles: candles,
              witnessStyle: style,
              plot: (viewport, scale, _) {
                view = viewport;
                price = scale;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ));

  Future<void> doubleTap(WidgetTester tester, Offset point) async {
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 320));
  }

  testWidgets('latest revealed action keeps price and time zoom',
      (tester) async {
    await mount(tester);
    const actionKey = ValueKey('preview-chart-latest-revealed');
    Future<void> scroll(Offset position, Offset delta) async {
      tester.binding.handlePointerEvent(PointerScrollEvent(
        position: position, scrollDelta: delta, kind: PointerDeviceKind.mouse,
      ));
      await tester.pump();
    }
    await scroll(const Offset(160, 140), const Offset(0, -45));
    await scroll(const Offset(472, 140), const Offset(0, 35));
    final width = view.barWidth;
    final margin = view.rightMarginBars;
    final manual = domain(price);
    final latest = find.byKey(actionKey);
    expect(latest, findsOneWidget);
    expect(tester.getSize(latest).shortestSide, greaterThanOrEqualTo(44));
    await tester.tap(latest);
    await tester.pump(const Duration(milliseconds: 350));
    expect(view.scrollBars, 0);
    expect(view.barWidth, width);
    expect(view.rightMarginBars, margin);
    expect(domain(price), manual);
    expect(latest, findsNothing);
    expect(view.chartX(index: candles.length - 1,
        candleCount: candles.length, plotWidth: 436), inInclusiveRange(0, 436));
  });

  testWidgets('compact controls and ruler resizing preserve a manual view',
      (tester) async {
    await mount(tester, 'en', const PineViewportWitnessStyle(
      reserveCompactLegend: true, fling: true, editDrawings: true,
    ));
    Future<void> move(Offset point, Offset shift) async {
      final drag = await tester.startGesture(point);
      await drag.moveBy(shift);
      await tester.pump();
      await drag.moveBy(shift);
      await drag.up();
      await tester.pump(const Duration(milliseconds: 350));
    }

    await move(const Offset(465, 100), const Offset(0, 28));
    await move(const Offset(160, 320), const Offset(29, 0));
    final zoomed = view;
    final manual = domain(price);
    expect(zoomed, isNot(initial));

    await mount(tester, 'en', const PineViewportWitnessStyle(
      reserveCompactLegend: true, calendarGrid: true,
    ));
    expect((view, domain(price)), (zoomed, manual));

    double centerOrdinal(double width) => (width / 2 - view.chartX(
      index: 0, candleCount: candles.length, plotWidth: width,
    )) / view.barWidth;
    final priorCenter = centerOrdinal(436);
    await mount(tester, 'en', const PineViewportWitnessStyle(
      reserveCompactLegend: true, calendarGrid: true, priceWidth: 92,
    ));
    expect(view.barWidth, zoomed.barWidth);
    expect(centerOrdinal(408), closeTo(priorCenter, 1e-9));
    expect(domain(price), manual);
  });

  testWidgets('wheel zoom anchors the pointer and targets only its own axis',
      (tester) async {
    await mount(tester);
    Future<void> scroll(Offset position, Offset delta) async {
      tester.binding.handlePointerEvent(PointerScrollEvent(
        position: position, scrollDelta: delta, kind: PointerDeviceKind.mouse,
      ));
      await tester.pump();
    }
    const width = 436.0;
    const x = 164.0;
    double ordinal() => (x - view.chartX(
      index: 0, candleCount: candles.length, plotWidth: width,
    )) / view.barWidth;
    final anchor = ordinal();
    await scroll(const Offset(x, 140), const Offset(0, -42));
    expect(view.barWidth, greaterThan(initial.barWidth));
    expect(ordinal(), closeTo(anchor, 1e-9));
    final zoomed = view;
    final originalPrice = domain(price);
    await scroll(const Offset(472, 140), const Offset(0, 28));
    expect(view, zoomed);
    expect(domain(price), isNot(originalPrice));
    final manualPrice = domain(price);
    await scroll(const Offset(472, 320), const Offset(0, 80));
    expect((view, domain(price)), (zoomed, manualPrice));
    await scroll(const Offset(x, 140), const Offset(-32, 0));
    expect(view.scrollBars, greaterThan(zoomed.scrollBars));
    expect(view.barWidth, zoomed.barWidth);
    expect(domain(price), manualPrice);
  });

  testWidgets('compact ruler touches reset one axis; gutter resets neither',
      (tester) async {
    await mount(tester);
    final autoscale = price;
    const vertical = Offset(465, 110);
    const horizontal = Offset(150, 320);
    Future<void> drag(Offset point, Offset shift) async {
      final finger = await tester.startGesture(point);
      await finger.moveBy(shift);
      await tester.pump();
      await finger.moveBy(shift);
      await tester.pump();
      await finger.up();
      await tester.pump(const Duration(milliseconds: 320));
    }

    await drag(vertical, const Offset(0, 32));
    final manual = price;
    expect(manual, isNot(autoscale));
    await drag(horizontal, const Offset(32, 0));
    final zoomed = view;
    expect(zoomed, isNot(initial));
    expect(price, manual);

    // Both pairs are close enough for Flutter to recognize a double tap;
    // crossing the price/plot or time/plot boundary must not reset a scale.
    for (final (a, b) in const [
      (Offset(432, 100), Offset(439, 100)),
      (Offset(150, 304), Offset(150, 311)),
    ]) {
      await tester.tapAt(a);
      await tester.pump(const Duration(milliseconds: 45));
      await tester.tapAt(b);
      await tester.pump(const Duration(milliseconds: 320));
      expect((view, price), (zoomed, manual));
    }

    await doubleTap(tester, const Offset(475, 320));
    expect((view, price), (zoomed, manual));
    double centerOrdinal() => (218 - view.chartX(
        index: 0, candleCount: candles.length, plotWidth: 436)) / view.barWidth;
    final center = centerOrdinal();
    await doubleTap(tester, horizontal);
    expect(view.barWidth, initial.barWidth);
    expect(centerOrdinal(), closeTo(center, 1e-9),
        reason: 'time scale reset does not jump away from history');
    expect(price, manual);

    await drag(horizontal, const Offset(32, 0));
    final zoomedAgain = view;
    await doubleTap(tester, vertical);
    expect((view, domain(price)), (zoomedAgain, domain(autoscale)));
    await doubleTap(tester, const Offset(150, 120));
    expect((view, domain(price)), (initial, domain(autoscale)));
  });

  testWidgets(
      'compact rulers expose localized separate semantic and key actions',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await mount(tester);
    final autoscale = price;
    Future<void> invoke(String label, SemanticsAction action) async {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(node.getSemanticsData().hasAction(action), isTrue);
      node.owner!.performAction(node.id, action);
      await tester.pump();
    }

    await invoke('Price scale', SemanticsAction.increase);
    final manual = price;
    expect(manual.maximum - manual.minimum,
        lessThan(autoscale.maximum - autoscale.minimum));
    expect(view, initial);
    await invoke('Time scale', SemanticsAction.increase);
    final zoomed = view;
    expect(zoomed, isNot(initial));
    expect(price, manual);
    await invoke('Price scale', SemanticsAction.tap);
    expect((view, domain(price)), (zoomed, domain(autoscale)));
    await invoke('Time scale', SemanticsAction.tap);
    expect(view.barWidth, initial.barWidth);
    expect(view.scrollBars, closeTo(initial.scrollBars, 1e-9));
    expect(domain(price), domain(autoscale));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(view.barWidth, initial.barWidth);
    expect(view.scrollBars, closeTo(initial.scrollBars, 1e-9));
    expect(price, isNot(autoscale));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(domain(price), domain(autoscale));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(view, isNot(initial));
    expect(domain(price), domain(autoscale));

    await mount(tester, 'ar');
    expect(find.bySemanticsLabel('مقياس السعر'), findsOneWidget);
    expect(find.bySemanticsLabel('مقياس الزمن'), findsOneWidget);
    await invoke('مقياس الزمن', SemanticsAction.tap);
    expect(view.barWidth, initial.barWidth);
    expect(view.scrollBars, closeTo(initial.scrollBars, 1e-9));
    semantics.dispose();
  });
}
