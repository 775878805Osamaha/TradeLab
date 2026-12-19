import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:tradelab_flutter/chart/chart_time_ruler.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_time_axis_gesture.dart';
import 'package:tradelab_flutter/chart/chart_price_axis_gesture.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';

http.Response bars(int ms,int count,{int? omitIndex}) {
  final start=DateTime.utc(2026,1,1).millisecondsSinceEpoch;
  return http.Response(jsonEncode([
    for (var i = 0; i < count; i++)
      if (i != omitIndex)
        [start + i * ms, '10', '12', '9', '11', '1', start + (i + 1) * ms - 1],
  ]),200);
}

void main() {
  testWidgets('price ruler anchors linear log and inverted scales at first contact',
      (tester) async {
    for (final logarithmic in [false, true]) {
      for (final inverted in [false, true]) {
        var scale = ChartPriceScale(100, 400, 240,
          logarithmic: logarithmic, inverted: inverted);
        final original = scale.price(80);
        var starts = 0;
        var resets = 0;
        var menus = 0;
        var travel = 0.0;
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
          child: SizedBox(width: 61, height: 240, child: ChartPriceAxisGesture(
            key: const Key('test-price-ruler'),
            onStart: () => starts++,
            onZoom: (dy, anchor) {
              expect(anchor, closeTo(80, .01));
              travel += dy;
              scale = scale.dragPriceAxis(deltaY: dy, focalY: anchor);
            },
            onReset: () => resets++, onMenu: () => menus++,
          )),
        ))));
        final rect = tester.getRect(find.byKey(const Key('test-price-ruler')));
        final touch = await tester.startGesture(rect.topLeft + const Offset(30,80));
        await touch.moveBy(const Offset(0,-35));
        await touch.moveBy(const Offset(0,-15));
        await touch.up();
        await tester.pumpAndSettle();
        expect(starts, 1);
        expect(travel, closeTo(-50,.01));
        expect(scale.price(80), closeTo(original,1e-8));
        expect(scale.maximum-scale.minimum, lessThan(300));
        await tester.tapAt(rect.center);
        await tester.pump(const Duration(milliseconds:70));
        await tester.tapAt(rect.center);
        await tester.pumpAndSettle();
        expect(resets, 1);
        await tester.longPressAt(rect.center);
        await tester.pumpAndSettle();
        expect(menus, 1);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('time ruler captures first touch, isolates timezone and supports accessibility',
      (tester) async {
    final samples = <(double, double)>[];
    var starts = 0;
    var resets = 0;
    await tester.pumpWidget(MaterialApp(locale: const Locale('en'), home: Scaffold(body: Center(
      child: SizedBox(width: 320, height: 40, child: ChartTimeAxisGesture(
        key: const Key('test-ruler'), plotWidth: 259,
        onStart: () => starts++,
        onZoom: (dx, anchor) => samples.add((dx, anchor)),
        onReset: () => resets++,
        child: const SizedBox.expand(),
      )),
    ))));
    final rect = tester.getRect(find.byKey(const Key('test-ruler')));
    final touch = await tester.startGesture(rect.topLeft + const Offset(60, 20));
    await touch.moveBy(const Offset(35, 0));
    await touch.moveBy(const Offset(15, 0));
    await touch.up();
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(samples, isNotEmpty);
    expect(samples.every((sample) => (sample.$2 - 60).abs() < .01), isTrue);
    expect(samples.fold<double>(0, (sum, sample) => sum + sample.$1),
      closeTo(50, .01));

    final count = samples.length;
    await tester.dragFrom(rect.topLeft + const Offset(290, 20),
      const Offset(-45, 0));
    await tester.pumpAndSettle();
    expect(samples.length, count);
    expect(starts, 1);

    final semantics = tester.widget<Semantics>(find.byWidgetPredicate((w) =>
      w is Semantics && w.properties.label == 'Time scale'));
    semantics.properties.onIncrease!();
    expect(samples.last, (24.0,129.5));
    semantics.properties.onDecrease!();
    expect(samples.last, (-24.0,129.5));
    semantics.properties.onTap!();
    expect(resets, 1);
    expect(tester.takeException(), isNull);
  });

  Future<void> openAtPhoneSize(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const TradeLabApp());
    await tester.pumpAndSettle();
  }

  testWidgets('opens approved RTL chart in analysis mode', (tester) async {
    await openAtPhoneSize(tester);
    expect(find.text('XAUUSD'), findsWidgets);
    expect(find.byKey(const Key('chart-reference-header')), findsOneWidget);
    expect(find.byKey(const Key('chart-reference-toolbar')), findsOneWidget);
    expect(find.textContaining('لا توجد أسعار موثقة'), findsOneWidget);
    expect(find.text('1 دق'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.textContaining('اربط حساب cTrader من شاشة الحساب'), findsOneWidget);
    expect(find.text('معاينة'), findsNothing);
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('empty chart opens existing symbol search and account', (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byKey(const Key('chart-empty-choose-symbol')));
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('chart-symbol-search'));
    expect(search.hitTestable(), findsOneWidget);
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: search), findsOneWidget);
    final labels = MaterialLocalizations.of(tester.element(search));
    expect(find.byWidgetPredicate((widget) => widget is ModalBarrier &&
      widget.dismissible && widget.semanticsLabel == labels.scrimLabel &&
      widget.semanticsOnTapHint == labels.scrimOnTapHint(labels.bottomSheetLabel)),
      findsOneWidget);
    final sheetBounds = tester.getRect(sheet);
    expect(sheetBounds.top, greaterThan(0));
    // The custom symbol sheet dismisses by its localized modal barrier.
    await tester.tapAt(Offset(sheetBounds.center.dx, sheetBounds.top / 2));
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(sheet, findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-empty-open-account')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-empty-open-account')).hitTestable(), findsNothing);
    final nav = find.byKey(const ValueKey('trade-shell-tab-3'));
    final semantics = tester.getSemantics(nav);
    expect(semantics.flagsCollection.isSelected.toBoolOrNull(), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart tools touch the bottom navigation without an info footer',
      (tester) async {
    await openAtPhoneSize(tester);
    final toolbar = find.byKey(const Key('chart-reference-toolbar'));
    final navigation = find.byKey(const Key('trade-shell-navigation'));
    expect(toolbar, findsOneWidget);
    expect(navigation, findsOneWidget);
    expect(tester.getTopLeft(navigation).dy -
        tester.getBottomLeft(toolbar).dy, closeTo(0, 1));
    expect(find.byKey(const Key('chart-interaction-hint-overlay')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone chart toolbar never shows a partial action at rest',
      (tester) async {
    await openAtPhoneSize(tester);
    final toolbar = find.byKey(const Key('chart-toolbar-scroll'));
    final symbol = find.byKey(const Key('symbol-picker'));
    final interval = find.byKey(const Key('timeframe-picker'));
    final type = find.byTooltip('نوع الشموع');
    final replay = find.byTooltip('تشغيل Replay داخل الشارت');
    final drawings = find.byTooltip('أدوات الرسم');
    final analysis = find.byTooltip('محور التحليل');
    for (final glyph in ['candles', 'replay', 'draw', 'sliders']) {
      expect(find.descendant(of: toolbar,
          matching: find.byKey(ValueKey('trade-vector-$glyph'))), findsOneWidget);
    }
    final indicator = find.descendant(of: toolbar, matching: find.byTooltip('المؤشرات'));
    final date = find.byTooltip('الانتقال إلى تاريخ');
    for (final width in [320.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpAndSettle();
      final viewport = tester.getRect(toolbar);
      for (final control in [symbol, interval, type, replay, drawings, analysis,
        if (width == 390) indicator]) {
        final bounds = tester.getRect(control);
        expect(bounds.left, greaterThanOrEqualTo(viewport.left - .01));
        expect(bounds.right, lessThanOrEqualTo(viewport.right + .01));
        expect(bounds.height, greaterThanOrEqualTo(44));
      }
      final firstHidden = width == 320 ? indicator : date;
      expect(tester.getRect(firstHidden).right, closeTo(viewport.left, .01));
    }
    await tester.ensureVisible(date);
    await tester.tap(date);
    await tester.pumpAndSettle();
    expect(find.text('حمّل بيانات السوق أولًا للانتقال إلى تاريخ.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Replay cannot start without verified broker candles', (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('analysis hub opens above chart and routes to candle types',
      (tester) async {
    await openAtPhoneSize(tester);
    final chart = find.byKey(const Key('chart-gesture-area'));
    expect(chart, findsOneWidget);
    await tester.tap(find.byTooltip('محور التحليل'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('analysis-hub-sheet')), findsOneWidget);
    expect(find.byKey(const Key('analysis-action-saveLayout')), findsOneWidget);
    expect(chart, findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('analysis-action-chartType')));
    await tester.tap(find.byKey(const Key('analysis-action-chartType')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-type-bottom-sheet')), findsOneWidget);
    expect(chart, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chart, findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
  });

  testWidgets('analysis hub indicator catalog and Replay stay on chart',
      (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('محور التحليل'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('analysis-action-indicators')));
    await tester.tap(find.byKey(const Key('analysis-action-indicators')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('analysis-sma12-toggle')), findsOneWidget);
    await tester.tap(find.byKey(const Key('analysis-sma12-toggle')));
    await tester.pumpAndSettle();
    final emaToggle = find.byKey(const Key('analysis-ema14-toggle'));
    expect(emaToggle, findsOneWidget);
    await tester.tap(emaToggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(emaToggle).value, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('محور التحليل'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('analysis-action-replay')));
    await tester.tap(find.byKey(const Key('analysis-action-replay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
  });

  testWidgets('indicator preferences survive chart recreation through local storage',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await openAtPhoneSize(tester);
    Future<void> openIndicators() async {
      await tester.tap(find.byTooltip('محور التحليل'));
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('analysis-action-indicators'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
    }
    await openIndicators();
    final ema = find.byKey(const Key('analysis-ema14-toggle'));
    await tester.ensureVisible(ema);
    await tester.tap(ema);
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('ema-settings'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('overlay-length')), '0');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('overlay-apply'))).onPressed,
      isNull);
    await tester.enterText(find.byKey(const Key('overlay-length')), '50');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay-apply')));
    await tester.pumpAndSettle();
    final stored = await const FlutterSecureStorage().read(
      key: 'tradelab-chart-indicator-settings-v1');
    expect(stored, isNotNull);
    final saved = ChartIndicatorPreferences.decode(stored!);
    expect(saved.ema, isTrue);
    expect(saved.emaLength, 50);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const TradeLabApp());
    await tester.pumpAndSettle();
    await openIndicators();
    expect(tester.widget<SwitchListTile>(ema).value, isTrue);
    expect(find.text('المتوسط المتحرك الأسي (EMA 50)'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Heikin-Ashi and Range never show unlinked synthetic candles',
      (tester) async {
    var requests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((_) async {
      requests++;
      throw StateError('A cTrader market request must not be sent before authorization');
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    await tester.tap(find.byTooltip('نوع الشموع'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('chart-kind-heikinAshi')),
      160,
      scrollable: find.descendant(
        of: find.byKey(const Key('chart-type-grid')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const Key('chart-kind-heikinAshi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);

    await tester.tap(find.byTooltip('نوع الشموع'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('chart-kind-range')),
      160,
      scrollable: find.descendant(
        of: find.byKey(const Key('chart-type-grid')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const Key('chart-kind-range')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.textContaining('تيكات تجريبية'), findsNothing);
    expect(find.textContaining('تيكات BID الحقيقية'), findsOneWidget);
    expect(requests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart accepts one-finger drag and returns to latest', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var candleRequests = 0;
    final market = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      expect(request.url.queryParameters['interval'], '1m');
      candleRequests++;
      return bars(60000, 160);
    })), clock: () => DateTime.utc(2026, 12, 7, 12));
    addTearDown(market.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: market));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();

    expect(candleRequests, 1);
    expect(find.byKey(const Key('chart-source-empty')), findsNothing);
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    ChartViewport viewport() => painter().viewport as ChartViewport;
    expect(painter().candles.length, 160);
    expect(viewport().scrollBars, 0);

    final rect = tester.getRect(chart);
    final onPricePane = Offset(rect.left + (rect.width - 61) * .55, rect.center.dy);
    await tester.timedDragFrom(onPricePane, const Offset(100, 0),
      const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(viewport().scrollBars, greaterThan(0));

    final latest = find.byTooltip('العودة إلى أحدث شمعة');
    await tester.ensureVisible(latest);
    expect(latest.hitTestable(), findsOneWidget);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(viewport().scrollBars, 0);
    expect(painter().candles.length, 160);
    expect(candleRequests, 1, reason: 'Returning to the edge uses the same admitted series');
    expect(tester.takeException(), isNull);
  });

  testWidgets('chart tolerates a real one-to-two-to-one touch sequence',
      (tester) async {
    await openAtPhoneSize(tester);
    final chart = find.byKey(const Key('chart-gesture-area'));
    final center = tester.getCenter(chart);
    final first = await tester.startGesture(center, pointer: 1);
    await first.moveBy(const Offset(48, 0));
    await tester.pump(const Duration(milliseconds: 16));

    final second = await tester.startGesture(
        center + const Offset(35, 0), pointer: 2);
    await tester.pump(const Duration(milliseconds: 16));
    await first.moveBy(const Offset(-14, 0));
    await second.moveBy(const Offset(25, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await second.up();
    await tester.pump(const Duration(milliseconds: 16));
    await first.moveBy(const Offset(22, 0));
    await first.up();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(chart, findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
  });

  testWidgets('compact chart remains readable on narrow screens', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const TradeLabApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('Range candles selector has explicit settings', (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('نوع الشموع'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('chart-kind-range')),
      160,
      scrollable: find.descendant(
        of: find.byKey(const Key('chart-type-grid')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byKey(const Key('chart-kind-range')));
    await tester.pumpAndSettle();
    expect(find.text('إعدادات شموع المدى'), findsOneWidget);
    expect(find.text('1000'), findsOneWidget);
    await tester.tap(find.text('250'));
    await tester.pumpAndSettle();
    expect(find.text('مدى 250'), findsWidgets);
  });

  testWidgets('drawing picker offers price line, trend line, and Fibonacci',
      (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    expect(find.text('رسومات'), findsOneWidget);
    expect(find.byKey(const Key('drawing-tool-trendLine')), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawing-category-gann')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawing-tool-fibonacciRetracement')),
        findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('drawing-category-trend')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('drawing-category-trend')));
    await tester.pumpAndSettle();
    expect(find.text('خط اتجاه'), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawing-tool-trendLine')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('ray selection does not seed prices before cTrader is linked',
      (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawing-tool-ray')), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawing-tool-ray')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
  });

  testWidgets('sell-position shortcuts never seed an empty cTrader feed',
      (tester) async {
    await openAtPhoneSize(tester);
    // Price-specific shortcuts appear only with verified candles, unlike the
    // reference's nine general commands. They must not create sample prices.
    expect(find.byKey(const Key('drawing-rail-short')), findsNothing);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('drawing-category-tools')));
    await tester.tap(find.byKey(const Key('drawing-category-tools')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawing-general-eraser')), findsOneWidget);
    expect(find.byKey(const Key('drawing-tool-shortPosition')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // With no authorized cTrader candles, the screenshot's sample prices
    // must never appear as an invented position or market feed.
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('short-position-placement-hint')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('price rectangle remains unavailable without real XAUUSD candles',
      (tester) async {
    await openAtPhoneSize(tester);
    expect(find.byKey(const Key('drawing-rail-rectangle')), findsNothing);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('drawing-category-tools')));
    await tester.tap(find.byKey(const Key('drawing-category-tools')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawing-general-ruler')), findsOneWidget);
    expect(find.byKey(const Key('drawing-tool-priceRectangle')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('price-rectangle-placement-hint')), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('PROMPT 07 general zoom preserves empty real-feed state',
      (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('drawing-category-tools')));
    await tester.tap(find.byKey(const Key('drawing-category-tools')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawing-general-zoomIn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawing-general-action-zoomIn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
  });

  testWidgets('PROMPT 07 deleting no drawings cannot mutate market data',
      (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.byTooltip('أدوات الرسم'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('drawing-category-tools')));
    await tester.tap(find.byKey(const Key('drawing-category-tools')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('drawing-general-action-deleteDrawings')));
    await tester.pump();
    expect(find.text('لا توجد رسومات لحذفها'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
  });

  testWidgets('professional shell and watchlist remain usable at 320 logical pixels', (tester) async {
    final client = MockClient((request) async => http.Response('[]', 200));
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    final header = tester.getRect(find.byKey(const Key('chart-reference-header')));
    final indicator = tester.getRect(find.byKey(const Key('chart-header-indicator-action')));
    expect(indicator.bottom, lessThanOrEqualTo(header.bottom));
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    await tester.tap(find.text('قائمة المراقبة').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('market-source-strip')), findsOneWidget);
    expect(find.byKey(const Key('watchlist-row-XAUUSD')), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'BTC');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('watchlist-row-BTCUSDT')), findsOneWidget);
    expect(find.byKey(const Key('watchlist-row-XAUUSD')), findsNothing);
    await tester.tap(find.byTooltip('مسح البحث'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('watchlist-row-XAUUSD')), findsOneWidget);
    await tester.tap(find.text('النتائج').last);
    await tester.pumpAndSettle();
    expect(find.text('النتائج والتحليلات'), findsOneWidget);
    await tester.tap(find.text('الحساب').last);
    await tester.pumpAndSettle();
    expect(find.text('الحساب والإعدادات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigation retains results and account screens', (tester) async {
    await openAtPhoneSize(tester);
    await tester.tap(find.text('النتائج').last);
    await tester.pumpAndSettle();
    expect(find.text('النتائج والتحليلات'), findsOneWidget);
    expect(find.text('صافي الربح'), findsOneWidget);
    await tester.tap(find.text('الحساب').last);
    await tester.pumpAndSettle();
    expect(find.text('الحساب والإعدادات'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('dark-mode-switch')),
        180, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dark-mode-switch')), findsOneWidget);
  });

  testWidgets('timeframe favorites update immediately and survive reopening picker', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final controller = MarketController(api: MarketApi(client: MockClient(
      (_) async => http.Response('[]', 200))));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-timeframe-3m')), findsNothing);
    final star = find.byKey(const Key('timeframe-star-3m'));
    await tester.ensureVisible(star);
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-timeframe-3m')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-timeframe-3m')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('timeframe-picker')),
      matching: find.text('3m')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('automatic range preflights source and switches only on full verified coverage',
      (tester) async {
    Completer<http.Response>? coarse;
    var coarseCalls = 0;
    final controller = MarketController(api:MarketApi(client:MockClient((request) async {
      if(request.url.path!='/api/v3/klines') return http.Response('[]',200);
      final interval=request.url.queryParameters['interval'];
      if(interval=='30m') {
        coarseCalls++;
        coarse = Completer<http.Response>();
        return coarse!.future;
      }
      expect(interval,'1m');
      return bars(60000,120);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(320,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller:controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')),'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    final go=find.byTooltip('الانتقال إلى تاريخ');
    final chart=find.byKey(const Key('chart-gesture-area'));
    void expectFrame(String value) {
      final dynamic painter = tester.widget<CustomPaint>(find.descendant(
        of:chart,matching:find.byType(CustomPaint)).first).painter;
      expect(painter.timeframe,value);
    }
    Future<void> tryDay() async {
      await tester.ensureVisible(go);
      await tester.tap(go);
      await tester.pumpAndSettle();
      final day=find.byKey(const Key('chart-go-preset-dayWindow'));
      await tester.ensureVisible(day);
      await tester.tap(day);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ضبط تلقائي'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chart-auto-range-cancel')),findsOneWidget);
    }
    await tryDay();
    expectFrame('1m');
    coarse!.complete(bars(1800000,4));
    await tester.pumpAndSettle();
    expectFrame('1m');
    expect(find.text('المصدر لم يرجع تاريخًا يغطي كامل المدة. لم يتغير الشارت.'),findsOneWidget);
    await tester.pump(const Duration(seconds:5));
    await tester.pumpAndSettle();
    await tryDay();
    expectFrame('1m');
    coarse!.complete(bars(1800000,60,omitIndex:30));
    await tester.pumpAndSettle();
    expectFrame('1m');
    expect(find.text('المصدر لم يرجع تاريخًا يغطي كامل المدة. لم يتغير الشارت.'),findsOneWidget);
    await tester.pump(const Duration(seconds:5));
    await tester.pumpAndSettle();
    await tryDay();
    coarse!.complete(bars(1800000,60));
    await tester.pumpAndSettle();
    expectFrame('30m');
    expect(coarseCalls,3);
    expect(find.byKey(const Key('chart-auto-range-cancel')),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('go to date uses only loaded timestamps and keeps chart source', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final first = DateTime.utc(2026, 1, 1, 12).millisecondsSinceEpoch;
    var requests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      requests++;
      return http.Response(jsonEncode(List.generate(120, (i) {
        final time = first + i * 60000;
        return [time, '35000', '35200', '34700', '35100', '1', time + 59999];
      })), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    final go = find.byTooltip('الانتقال إلى تاريخ');
    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-go-single')));
    await tester.pumpAndSettle();
    expect(find.text('الانتقال إلى تاريخ (UTC)'), findsOneWidget);
    await tester.tap(find.text('انتقال'));
    await tester.pumpAndSettle();
    final chart = find.byKey(const Key('chart-gesture-area'));
    final dynamic painter = tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    final viewport = painter.viewport as ChartViewport;
    expect(viewport.scrollBars, greaterThan(0));
    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-go-range')));
    await tester.pumpAndSettle();
    final startField = find.byKey(const Key('chart-range-start'));
    final endField = find.byKey(const Key('chart-range-end'));
    final apply = find.byKey(const Key('chart-range-go'));
    await tester.enterText(startField, '2026-01-01 12:20');
    await tester.enterText(endField, '2026-01-01 12:10');
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(find.text('وقت النهاية يجب ألا يسبق البداية.'), findsOneWidget);
    await tester.enterText(endField, '2026-01-01 12:30');
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-range-go')), findsNothing);
    final dynamic after = tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    final fitted = after.viewport as ChartViewport;
    final plot = tester.getSize(chart).width - 61;
    expect(fitted.indexAt(x: plot / 2, plotWidth: plot, candleCount: 120), 25);
    expect(fitted.visibleIndices(plotWidth: plot, candleCount: 120, overdraw: 0).$1,
      lessThanOrEqualTo(20));
    expect(fitted.visibleIndices(plotWidth: plot, candleCount: 120, overdraw: 0).$2,
      greaterThan(30));
    expect(identical(after.candles, painter.candles), isTrue);

    expect(find.text('شموع Binance'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(320, 844));
    await tester.pumpAndSettle();
    Future<void> openExactMinute() async {
      await tester.ensureVisible(go);
      await tester.tap(go);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chart-go-minute')));
      await tester.pumpAndSettle();
    }
    dynamic currentPainter() => tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    Future<void> choosePreset(String id) async {
      await tester.ensureVisible(go);
      await tester.tap(go);
      await tester.pumpAndSettle();
      final action = find.byKey(Key('chart-go-preset-$id'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
    }
    final beforeShortcut = currentPainter().viewport as ChartViewport;
    await choosePreset('dayWindow');
    expect(find.text('التاريخ المحمّل لا يغطي هذه المدة. اختر مدة أقصر أو حمّل شموعًا أقدم.'), findsOneWidget);
    expect(currentPainter().viewport, same(beforeShortcut));
    await choosePreset('halfHour');
    final shortcutView = currentPainter().viewport as ChartViewport;
    final quickPlot = tester.getSize(chart).width - 61;
    final quickIndices = shortcutView.visibleIndices(plotWidth: quickPlot,candleCount:120,overdraw:0);
    expect(quickIndices.$1,lessThanOrEqualTo(90));
    expect(quickIndices.$2,120);
    expect(requests,1);
    final minuteInput = find.byKey(const Key('chart-minute-input'));
    final minuteGo = find.byKey(const Key('chart-minute-go'));
    await openExactMinute();
    await tester.enterText(minuteInput, '٢٠٢٦-٠٢-٣٠ ١٢:٤٢');
    await tester.tap(minuteGo);
    await tester.pumpAndSettle();
    expect(find.text('اكتب تاريخًا ووقتًا صالحين كما في المثال.'), findsOneWidget);
    await tester.enterText(minuteInput, '٢٠٢٦-٠١-٠١ ١٢:٤٢');
    await tester.tap(minuteGo);
    await tester.pumpAndSettle();
    final minuteViewport = currentPainter().viewport as ChartViewport;
    final compactPlot = tester.getSize(chart).width - 61;
    expect(minuteViewport.indexAt(x: compactPlot / 2,
      plotWidth: compactPlot, candleCount: 120), 42);

    final replayToggle = find.byTooltip('تشغيل Replay داخل الشارت');
    await tester.ensureVisible(replayToggle);
    await tester.tap(replayToggle);
    await tester.pumpAndSettle();
    final replayCount = (currentPainter().candles as List<Object?>).length;
    expect(replayCount, 60);
    final replayViewport = currentPainter().viewport as ChartViewport;
    await openExactMinute();
    await tester.enterText(minuteInput, '2026-01-01 13:50');
    await tester.tap(minuteGo);
    await tester.pumpAndSettle();
    expect(find.text('لا توجد شمعة مُغلقة في الدقيقة المحددة ضمن التاريخ المعروض.'),
      findsOneWidget);
    expect(currentPainter().viewport, same(replayViewport));
    expect((currentPainter().candles as List<Object?>).length, replayCount);
    final times = currentPainter().timestamps as List<int>;
    final timeZone = find.byKey(const Key('chart-time-zone-menu'));
    expect(timeZone, findsOneWidget);
    await tester.tap(timeZone);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-time-zone-sanaa')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('توقيت الشارت: صنعاء'), findsOneWidget);
    expect(currentPainter().symbolSettings.timeZone, ChartTimeZone.sanaa);
    expect(currentPainter().viewport, same(replayViewport));
    expect(currentPainter().timestamps, times);
    expect((currentPainter().candles as List<Object?>).length, replayCount);
    final saved = await const FlutterSecureStorage().read(
      key: 'tradelab-chart-symbol-settings-v1');
    expect(ChartSymbolSettings.decode(saved!).timeZone, ChartTimeZone.sanaa);

    // A Sana'a wall-clock request maps to a verified UTC open, and a
    // future request in the same zone still cannot reveal Replay data.
    final inputClock = find.byKey(const Key('chart-input-clock'));
    await openExactMinute();
    await tester.tap(inputClock);
    await tester.pumpAndSettle();
    await tester.enterText(minuteInput, '٢٠٢٦-٠١-٠١ ١٥:٢٥');
    await tester.tap(minuteGo);
    await tester.pumpAndSettle();
    final localView = currentPainter().viewport as ChartViewport;
    expect(localView.indexAt(x: compactPlot / 2, plotWidth: compactPlot,
      candleCount: replayCount), 25);
    await openExactMinute();
    await tester.tap(inputClock);
    await tester.pumpAndSettle();
    await tester.enterText(minuteInput, '2026-01-01 16:50');
    await tester.tap(minuteGo);
    await tester.pumpAndSettle();
    expect(currentPainter().viewport, same(localView));
    expect((currentPainter().candles as List<Object?>).length, replayCount);

    await tester.ensureVisible(go);
    await tester.tap(go);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-go-range')));
    await tester.pumpAndSettle();
    await tester.tap(inputClock);
    await tester.pumpAndSettle();
    await tester.enterText(startField, '2026-01-01 15:10');
    await tester.enterText(endField, '2026-01-01 15:20');
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(apply, findsNothing);
    final localRange = currentPainter().viewport as ChartViewport;
    expect(localRange.indexAt(x: compactPlot / 2, plotWidth: compactPlot,
      candleCount: replayCount), 15);
    expect(currentPainter().timestamps, times);
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('watchlist opens chart and never retains another instrument candles', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final client = MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode([
        [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
        [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
      ]), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('قائمة المراقبة').last);
    await tester.pumpAndSettle();
    final btc = find.byKey(const Key('watchlist-row-BTCUSDT'));
    await tester.ensureVisible(btc);
    await tester.tap(btc);
    await tester.pumpAndSettle();
    expect(find.text('شموع Binance'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsNothing);
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'XAU');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-symbol-option-BTCUSDT')), findsNothing);
    await tester.tap(find.byKey(const Key('chart-symbol-option-XAUUSD')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.text('شموع Binance'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late Binance history cannot repaint unlinked gold chart', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final delayed = Completer<http.Response>();
    var requests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) {
      if (request.url.path == '/api/v3/klines') {
        requests++;
        return delayed.future;
      }
      return Future.value(http.Response('[]', 200));
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(requests, 1);
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const Key('chart-symbol-option-XAUUSD')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    delayed.complete(http.Response(jsonEncode([
      [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
      [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
    ]), 200));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-source-empty')), findsOneWidget);
    expect(find.text('شموع Binance'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching to Binance loads verified candles, not design fixtures', (tester) async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode([
        [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
        [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
      ]), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'initial chart layout');
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'symbol picker layout');
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'Binance chart layout');
    expect(find.text('شموع Binance'), findsOneWidget);
    // Source details remain accessible in the chart-header tooltip, rather
    // than occupying the deleted footer below the drawing toolbar.
    expect(find.byTooltip('شموع Binance · آخر شمعة 22:28 UTC'), findsOneWidget);
    expect(find.textContaining('شموع Binance ·'), findsNothing);
    expect(find.textContaining('جارِ تحميل شموع'), findsNothing);
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsNothing);
    final rail = tester.getRect(find.byKey(const Key('chart-drawing-rail')));
    final plot = tester.getRect(find.byKey(const Key('chart-gesture-area')));
    expect(plot.bottom - rail.bottom, greaterThanOrEqualTo(32));
    final status = tester.getRect(find.byKey(const Key('chart-feed-status-badge')));
    final wave = tester.getRect(find.byKey(const Key('chart-wave-badge')));
    expect(status.right, lessThanOrEqualTo(wave.left));
    final header = tester.getRect(find.byKey(const Key('chart-reference-header')));
    final action = tester.getRect(find.byKey(const Key('chart-header-indicator-action')));
    expect(action.bottom, lessThanOrEqualTo(header.bottom));
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('analysis-native-study-picker')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('محور التحليل'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('analysis-action-indicators')));
    await tester.tap(find.byKey(const Key('analysis-action-indicators')));
    await tester.pumpAndSettle();
    final trendToggle = find.byKey(const Key('analysis-supertrend-toggle'));
    expect(trendToggle, findsOneWidget);
    await tester.ensureVisible(trendToggle);
    await tester.tap(trendToggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(trendToggle).value, isTrue);
    final picker = find.byKey(const Key('analysis-native-study-picker'));
    expect(picker, findsOneWidget);
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('MACD 12/26/9').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('RSI 14').last);
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('study-settings-macd'));
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('study-length')), '30');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('study-apply'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('study-length')), '10');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-apply')));
    await tester.pumpAndSettle();
    expect(find.text('MACD 10/26/9'), findsOneWidget);
    final down = find.byKey(const Key('study-down-macd'));
    await tester.ensureVisible(down);
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(down).onPressed,isNull);
    final up = find.byKey(const Key('study-up-macd'));
    await tester.ensureVisible(up);
    await tester.tap(up);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(up).onPressed,isNull);
    final hideMacd=find.byKey(const Key('study-visibility-macd'));
    await tester.ensureVisible(hideMacd);
    await tester.tap(hideMacd);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(hideMacd).tooltip,'إظهار المؤشر');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-native-study-pane-macd')),findsNothing);
    expect(find.byKey(const Key('chart-native-study-pane-rsi')),findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    final hideAll=find.byKey(const Key('study-hide-all'));
    await tester.ensureVisible(hideAll);
    await tester.tap(hideAll);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-study-stack')),findsNothing);
    expect(find.byKey(const Key('chart-shared-time-ruler')),findsNothing);
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    final showAll=find.byKey(const Key('study-show-all'));
    await tester.ensureVisible(showAll);
    await tester.tap(showAll);
    await tester.pumpAndSettle();
    expect(find.text('MACD 10/26/9'),findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-native-study-pane-macd')), findsOneWidget);
    expect(find.byKey(const Key('chart-native-study-pane-rsi')), findsOneWidget);
    final stackFinder = find.byKey(const Key('chart-study-stack'));
    final resizeHandle = find.byKey(const Key('chart-study-resize-handle'));
    final initialStack = tester.getRect(stackFinder);
    expect(resizeHandle, findsOneWidget);
    await tester.drag(resizeHandle, const Offset(0, -45));
    await tester.pumpAndSettle();
    expect(tester.getRect(stackFinder).height, greaterThan(initialStack.height));
    final resetAt = tester.getCenter(resizeHandle);
    await tester.tapAt(resetAt);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(resetAt);
    await tester.pumpAndSettle();
    expect(tester.getRect(stackFinder).height, closeTo(initialStack.height, 2));
    final frame=find.byKey(const Key('study-pane-frame-macd'));
    final otherFrame=find.byKey(const Key('study-pane-frame-rsi'));
    final paneResize=find.byKey(const Key('study-pane-resize-macd'));
    final initialPaneHeight=tester.getSize(frame).height;
    final initialOtherHeight=tester.getSize(otherFrame).height;
    await tester.drag(paneResize,const Offset(0,24));
    await tester.pumpAndSettle();
    expect(tester.getSize(frame).height,greaterThan(initialPaneHeight));
    expect(tester.getSize(otherFrame).height,closeTo(initialOtherHeight,.01));
    // The enlarged pane may extend below the scroll viewport.
    await tester.ensureVisible(paneResize);
    await tester.tap(paneResize);
    await tester.pump(const Duration(milliseconds:70));
    await tester.tap(paneResize);
    await tester.pumpAndSettle();
    expect(tester.getSize(frame).height,closeTo(initialPaneHeight,.01));
    await tester.drag(stackFinder,const Offset(0,80));
    await tester.pumpAndSettle();
    final stack = tester.getRect(stackFinder);
    final sharedRuler = find.byKey(const Key('chart-shared-time-ruler'));
    expect(sharedRuler, findsOneWidget);
    final ruler = tester.getRect(sharedRuler);
    final pricePane = tester.getRect(find.byKey(const Key('chart-gesture-area')));
    expect(ruler.height, 24);
    expect(ruler.top, greaterThanOrEqualTo(stack.bottom - .01));
    expect(stack.top, greaterThanOrEqualTo(pricePane.bottom - .01));
    expect(ruler.left, closeTo(pricePane.left, .01));
    expect(ruler.width, closeTo(pricePane.width, .01));
    final timeZone = find.byKey(const Key('chart-time-zone-menu'));
    expect(timeZone, findsOneWidget);
    expect(tester.getRect(timeZone).right, ruler.right);
    await tester.tap(timeZone);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-time-zone-utc')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('توقيت الشارت: UTC'), findsOneWidget);
    expect(tester.getRect(sharedRuler), ruler);
    final gesture = await tester.startGesture(pricePane.center);
    await tester.pump(const Duration(milliseconds: 650));
    final studyPane = tester.widget<ChartStudyPane>(
      find.byKey(const Key('chart-native-study-pane-macd')));
    expect(studyPane.crosshairX, isNotNull);
    final rulerPainter = tester.widget<CustomPaint>(find.descendant(
      of: sharedRuler,
      matching: find.byWidgetPredicate((widget) =>
        widget is CustomPaint && widget.painter is ChartTimeRulerPainter),
    )).painter as ChartTimeRulerPainter;
    expect(rulerPainter.crosshairX, studyPane.crosshairX);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(
      find.byKey(const Key('chart-native-study-pane-macd'))).crosshairX,
      studyPane.crosshairX);
    await tester.tapAt(pricePane.center);
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(
      find.byKey(const Key('chart-native-study-pane-macd'))).crosshairX, isNull);

    final studyGesture = find.byKey(const Key('chart-study-gesture-macd'));
    final macdPane = find.byKey(const Key('chart-native-study-pane-macd'));
    final rsiPane = find.byKey(const Key('chart-native-study-pane-rsi'));
    final studyBounds = tester.getRect(studyGesture);
    final axisControl = find.byKey(const Key('study-axis-macd'));
    final beforeStudyZoom = tester.widget<ChartStudyPane>(macdPane).viewport;
    await tester.drag(axisControl, const Offset(0,-25));
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(macdPane).scaleTransform.factor, lessThan(1));
    expect(tester.widget<ChartStudyPane>(rsiPane).scaleTransform.factor, 1);
    expect(tester.widget<ChartStudyPane>(macdPane).viewport, beforeStudyZoom);
    await tester.tap(axisControl);
    await tester.pump(const Duration(milliseconds:70));
    await tester.tap(axisControl);
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(macdPane).scaleTransform.factor, 1);
    final press = await tester.startGesture(studyBounds.center);
    await tester.pump(const Duration(milliseconds: 650));
    final x = tester.widget<ChartStudyPane>(macdPane).crosshairX;
    expect(x, isNotNull);
    expect(tester.widget<ChartStudyPane>(rsiPane).crosshairX, x);
    await press.moveBy(const Offset(18, 0));
    await tester.pump();
    final movedX = x! + 18;
    expect(tester.widget<ChartStudyPane>(macdPane).crosshairX, closeTo(movedX, .01));
    await press.up();
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(macdPane).crosshairX, closeTo(movedX, .01));
    expect(tester.widget<ChartStudyPane>(rsiPane).crosshairX, closeTo(movedX, .01));
    await tester.tapAt(studyBounds.center);
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(macdPane).crosshairX, isNull);
    expect(tester.widget<ChartStudyPane>(rsiPane).crosshairX, isNull);

    final initialWidth = tester.widget<ChartStudyPane>(macdPane).viewport.barWidth;
    final left = await tester.startGesture(studyBounds.center - const Offset(35, 0));
    final right = await tester.startGesture(studyBounds.center + const Offset(35, 0));
    await tester.pump();
    await left.moveBy(const Offset(-15, 0));
    await right.moveBy(const Offset(15, 0));
    await tester.pump();
    await left.moveBy(const Offset(-20, 0));
    await right.moveBy(const Offset(20, 0));
    await tester.pump();
    final zoomed = tester.widget<ChartStudyPane>(macdPane).viewport;
    expect(zoomed.barWidth, greaterThan(initialWidth));
    expect(tester.widget<ChartStudyPane>(rsiPane).viewport, zoomed);
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    final timeAxis = find.byKey(const Key('chart-time-axis-gesture'));
    final beforeRulerZoom = tester.widget<ChartStudyPane>(macdPane).viewport;
    await tester.dragFrom(Offset(ruler.left + 90, ruler.center.dy), const Offset(65, 0));
    await tester.pumpAndSettle();
    final rulerZoom = tester.widget<ChartStudyPane>(macdPane).viewport;
    expect(rulerZoom.barWidth, greaterThan(beforeRulerZoom.barWidth));
    expect(tester.widget<ChartStudyPane>(rsiPane).viewport, rulerZoom);
    expect(timeAxis, findsOneWidget);
    await tester.tapAt(Offset(ruler.left + 90, ruler.center.dy));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(Offset(ruler.left + 90, ruler.center.dy));
    await tester.pumpAndSettle();
    expect(tester.widget<ChartStudyPane>(macdPane).viewport.barWidth, closeTo(10, 1e-9));
    expect(tester.takeException(), isNull, reason: 'Multiple native indicator pane layout');
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('searchable catalog, study appearance and data inspection work from the actual chart', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(()=>FlutterSecureStorage.setMockInitialValues({}));
    final controller=MarketController(api:MarketApi(client:MockClient((request)async{
      if(request.url.path!='/api/v3/klines')return http.Response('[]',200);
      return http.Response(jsonEncode(List.generate(90,(i){
        final t=1700000000000+i*60000,p=35000+i;
        return [t,'$p','${p+5}','${p-2}','${p+2}','1',t+59999];
      })),200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller:controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')),'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    final library=find.byKey(const Key('study-open-search-catalog'));
    await tester.ensureVisible(library);
    await tester.tap(library);await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('study-catalog-search')),'RSI');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-catalog-star-rsi')));
    await tester.tap(find.byKey(const Key('study-catalog-add-rsi')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();await tester.pumpAndSettle();
    final row=find.byKey(const Key('study-row-rsi'));
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of:row,matching:find.text('RSI 14')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-width-3.0')));
    await tester.ensureVisible(find.byKey(const Key('study-guides-toggle')));
    await tester.tap(find.byKey(const Key('study-guides-toggle')));
    await tester.tap(find.byKey(const Key('study-appearance-apply')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();await tester.pumpAndSettle();
    final pane=tester.widget<ChartStudyPane>(find.byKey(const Key('chart-native-study-pane-rsi')));
    expect(pane.appearance.width,3);
    expect(pane.appearance.guides,isFalse);
    expect(pane.lines.single.values.last,100);
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of:row,matching:find.text('RSI 14')));
    await tester.pumpAndSettle();
    final collapse=find.byKey(const Key('study-collapse-toggle'));
    await tester.ensureVisible(collapse);
    await tester.tap(collapse);await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-appearance-apply')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();await tester.pumpAndSettle();
    final expand=find.byKey(const Key('study-expand-rsi'));
    expect(expand,findsOneWidget);
    expect(find.byKey(const Key('chart-native-study-pane-rsi')),findsNothing);
    expect(tester.getSize(find.byKey(const Key('study-pane-frame-rsi'))).height,36);
    await tester.tap(expand);await tester.pumpAndSettle();
    expect(expand,findsNothing);
    final restored=tester.widget<ChartStudyPane>(find.byKey(const Key('chart-native-study-pane-rsi')));
    expect(restored.appearance.width,3);
    expect(restored.appearance.guides,isFalse);
    expect(restored.lines.single.values.last,100);
    final favorites=await const FlutterSecureStorage().read(key:'tradelab-study-favorites-v1');
    expect(favorites,contains('rsi'));
    final data=find.byTooltip('نافذة البيانات');
    await tester.ensureVisible(data);
    await tester.tap(data);await tester.pumpAndSettle();
    expect(find.text('90 / 90'),findsOneWidget);
    expect(tester.widget<SelectableText>(find.byKey(const ValueKey('chart-data-Close'))).data,'35091.0');
    expect(find.byKey(const ValueKey('chart-data-RSI 14 · RSI')),findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-data-prev')));
    await tester.pumpAndSettle();
    expect(find.text('89 / 90'),findsOneWidget);
    final range=find.byKey(const Key('chart-data-range'));
    await tester.ensureVisible(range);
    await tester.tap(range);
    await tester.pumpAndSettle();
    expect(find.text('89 شمعة'),findsOneWidget);
    await tester.binding.handlePopRoute();await tester.pumpAndSettle();
    final focus=find.byKey(const Key('chart-data-focus'));
    await tester.ensureVisible(focus);
    await tester.tap(focus);await tester.pumpAndSettle();
    final updated=tester.widget<ChartStudyPane>(find.byKey(const Key('chart-native-study-pane-rsi')));
    expect(updated.crosshairX,isNotNull);
    final bounds=tester.getRect(find.byKey(const Key('chart-gesture-area')));
    final snap=ChartCrosshairSnap.resolve(viewport:updated.viewport,
      touchX:updated.crosshairX!,plotWidth:bounds.width-61,candleCount:updated.candleCount);
    expect(snap.index,88);
    expect(updated.lines.single.values.last,100);
    // A real responsive layout change must preserve the inspected candle
    // in both the chart and the shared study ruler.
    await tester.binding.setSurfaceSize(const Size(470,844));
    await tester.pumpAndSettle();
    final resized=tester.widget<ChartStudyPane>(find.byKey(const Key('chart-native-study-pane-rsi')));
    final resizedBounds=tester.getRect(find.byKey(const Key('chart-gesture-area')));
    expect(resized.crosshairX,isNotNull);
    expect(resized.crosshairX! / (resizedBounds.width - 61),
      closeTo(updated.crosshairX! / (bounds.width - 61), .001));
    expect(ChartCrosshairSnap.resolve(viewport:resized.viewport,
      touchX:resized.crosshairX!,plotWidth:resizedBounds.width-61,
      candleCount:resized.candleCount).index,88);
    await tester.binding.setSurfaceSize(const Size(390,844));
    await tester.pumpAndSettle();
    final restoredSize=tester.widget<ChartStudyPane>(find.byKey(const Key('chart-native-study-pane-rsi')));
    expect(ChartCrosshairSnap.resolve(viewport:restoredSize.viewport,
      touchX:restoredSize.crosshairX!,plotWidth:bounds.width-61,
      candleCount:restoredSize.candleCount).index,88);
    // Applying a new time margin on the settings screen keeps the exact
    // inspected candle at the same on-screen position in both panes.
    final analysisHub = find.byTooltip('محور التحليل');
    await tester.ensureVisible(analysisHub);
    await tester.tap(analysisHub);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إعداد التنسيق'));
    await tester.pumpAndSettle();
    final rightMargin = find.byKey(const Key('panel-margin-right'));
    await tester.ensureVisible(rightMargin);
    await tester.enterText(rightMargin, '12');
    await tester.tap(find.byKey(const Key('panel-apply')));
    await tester.pumpAndSettle();
    final withNewMargin = tester.widget<ChartStudyPane>(
      find.byKey(const Key('chart-native-study-pane-rsi')));
    expect(withNewMargin.viewport.rightMarginBars, 12);
    expect(withNewMargin.crosshairX, closeTo(restoredSize.crosshairX!, 1e-7));
    expect(ChartCrosshairSnap.resolve(viewport: withNewMargin.viewport,
      touchX: withNewMargin.crosshairX!, plotWidth: bounds.width - 61,
      candleCount: withNewMargin.candleCount).index, 88);
    final bookmarkButton=find.byTooltip('علامات الشارت');
    await tester.ensureVisible(bookmarkButton);
    await tester.tap(bookmarkButton);await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-bookmark-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-bookmark-name')),'Pivot 89');
    await tester.tap(find.byKey(const Key('chart-bookmark-save')));
    await tester.pumpAndSettle();
    expect(find.text('Pivot 89'),findsOneWidget);
    await tester.tap(find.text('Pivot 89'));await tester.pumpAndSettle();
    final chart=find.byKey(const Key('chart-gesture-area'));
    final dynamic painter=tester.widget<CustomPaint>(find.descendant(
      of:chart,matching:find.byType(CustomPaint)).first).painter;
    expect(painter.bookmarkMarks,[(index:88,name:'Pivot 89')]);
    final stored=await const FlutterSecureStorage().read(key:'tradelab-chart-bookmarks-v1');
    expect(stored,contains('Pivot 89'));
    expect(stored,contains('binance:public:BTCUSDT:'));
    await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
    await tester.pumpAndSettle();
    final smaToggle=find.byKey(const Key('analysis-sma12-toggle'));
    final emaToggle=find.byKey(const Key('analysis-ema14-toggle'));
    await tester.ensureVisible(smaToggle);await tester.tap(smaToggle);
    await tester.pumpAndSettle();
    await tester.ensureVisible(emaToggle);await tester.tap(emaToggle);
    await tester.pumpAndSettle();
    final styleButton=find.byKey(const Key('overlay-open-style'));
    await tester.ensureVisible(styleButton);await tester.tap(styleButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay-visible-sma')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay-style-apply')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();await tester.pumpAndSettle();
    final dynamic styledPainter=tester.widget<CustomPaint>(find.descendant(
      of:chart,matching:find.byType(CustomPaint)).first).painter;
    expect(styledPainter.smaValues,isNotNull);
    expect(styledPainter.emaValues,isNotNull);
    await tester.ensureVisible(data);await tester.tap(data);await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-data-SMA 12')),findsNothing);
    expect(find.byKey(const ValueKey('chart-data-EMA 14')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('object tree hides and restores an individual anchored drawing without deleting it',(tester)async{
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(()=>FlutterSecureStorage.setMockInitialValues({}));
    final controller=MarketController(api:MarketApi(client:MockClient((request)async{
      if(request.url.path!='/api/v3/klines')return http.Response('{"error":"offline fixture"}',503);
      return http.Response(jsonEncode(List.generate(100,(i){
        final p=35000+i;
        return [1700000000000+i*900000,'$p','${p+10}','${p-10}','${p+3}','1',
          1700000899999+i*900000];
      })),200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller:controller));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')),'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));await tester.pumpAndSettle();
    final chart=find.byKey(const Key('chart-gesture-area'));
    dynamic painter()=>tester.widget<CustomPaint>(find.descendant(of:chart,matching:find.byType(CustomPaint)).first).painter;
    final catalog=find.byKey(const Key('drawing-rail-open-catalog'));
    await tester.ensureVisible(catalog);await tester.tap(catalog);await tester.pumpAndSettle();
    final search=find.byKey(const Key('drawing-tools-search'));
    await tester.enterText(search,'رأسي');await tester.pumpAndSettle();
    final tool=find.byKey(const Key('drawing-tool-verticalLine'));
    await tester.ensureVisible(tool);await tester.tap(tool);await tester.pumpAndSettle();
    final bounds=tester.getRect(chart),v=painter().viewport as ChartViewport;
    final scale=painter().priceScale as ChartPriceScale;
    await tester.tapAt(Offset(bounds.left+v.chartX(index:88,candleCount:100,plotWidth:bounds.width-61),
      bounds.top+scale.y(35088)));
    await tester.pumpAndSettle();
    expect(painter().patterns.length,1);
    final original=painter().patterns.single;
    Future<void> tree()async{
      final hub=find.byTooltip('محور التحليل');
      await tester.ensureVisible(hub);await tester.tap(hub);await tester.pumpAndSettle();
      final action=find.byKey(const Key('analysis-action-objectTree'));
      await tester.ensureVisible(action);await tester.tap(action);await tester.pumpAndSettle();
    }
    final toggle=find.byKey(const Key('drawing-object-visibility-0'));
    await tree();await tester.tap(toggle);await tester.pumpAndSettle();
    expect(painter().patterns.length,1);
    expect(painter().patterns.single.hidden,isTrue);
    expect(painter().patterns.single.renderedAt(100),isFalse);
    await tree();
    expect(tester.widget<ListTile>(find.byKey(const Key('drawing-object-1-0'))).onTap,isNull);
    await tester.tap(toggle);await tester.pumpAndSettle();
    final restored=painter().patterns.single;
    expect(restored.hidden,isFalse);expect(restored.renderedAt(100),isTrue);
    expect(restored.start,same(original.start));expect(restored.end,same(original.end));
    expect(tester.takeException(),isNull);
  });

  testWidgets('major upgrade changes chart kind and price scale without fetching different OHLC',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var historyRequests = 0;
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      historyRequests++;
      return http.Response(jsonEncode(List.generate(100, (i) {
        final p = 35000 + i;
        return [1700000000000 + i * 900000, '$p', '${p+10}',
          '${p-10}', '${p+3}', '1', 1700000899999 + i * 900000];
      })), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final mountedAt = tester.binding.clock.now();
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    expect(historyRequests, 1);
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    final original = painter().candles;
    final beforeViewport = painter().viewport as ChartViewport;
    for (final kind in [ChartKind.line, ChartKind.area, ChartKind.bars,
        ChartKind.hollowCandles, ChartKind.steppedLine, ChartKind.highLow,
        ChartKind.hlcArea, ChartKind.markedLine, ChartKind.candles]) {
      await tester.tap(find.byTooltip('نوع الشموع'));
      await tester.pumpAndSettle();
      final option = find.byKey(Key('chart-kind-${kind.name}'));
      if (option.evaluate().isEmpty) {
        await tester.scrollUntilVisible(option, 120,
          scrollable: find.descendant(of: find.byKey(const Key('chart-type-grid')),
            matching: find.byType(Scrollable)).first);
      }
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(painter().kind, kind);
      expect(identical(painter().candles, original), isTrue);
      expect(painter().viewport, beforeViewport);
      expect(historyRequests, 1);
      expect(tester.takeException(), isNull);
    }
    final axis = find.byKey(const Key('chart-price-axis-gesture'));
    await tester.longPress(axis);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('price-mode-لوغاريتمي')));
    await tester.pumpAndSettle();
    final initialScale = painter().priceScale as ChartPriceScale;
    expect(initialScale.usesLogarithmic, isTrue);
    await tester.drag(axis, const Offset(0, -65));
    await tester.pumpAndSettle();
    final zoomedScale = painter().priceScale as ChartPriceScale;
    expect(zoomedScale.maximum - zoomedScale.minimum,
      lessThan(initialScale.maximum - initialScale.minimum));
    expect(find.byKey(const Key('chart-reset-price-scale')), findsOneWidget);
    await tester.longPress(axis);
    await tester.pumpAndSettle();
    final rangeState = tester.widget<Text>(
      find.byKey(const Key('price-axis-range-state')),
    );
    expect(rangeState.data, anyOf('مدى يدوي', 'Manual range'));
    await tester.tap(find.byKey(const Key('price-mode-لوغاريتمي')));
    await tester.pumpAndSettle();
    final preservedScale = painter().priceScale as ChartPriceScale;
    expect(preservedScale.minimum, zoomedScale.minimum);
    expect(preservedScale.maximum, zoomedScale.maximum);
    expect(find.byKey(const Key('chart-reset-price-scale')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-reset-price-scale')));
    await tester.pumpAndSettle();
    expect((painter().priceScale as ChartPriceScale).minimum, initialScale.minimum);
    await tester.longPress(axis);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('price-mode-invert')));
    await tester.pumpAndSettle();
    expect((painter().priceScale as ChartPriceScale).inverted, isTrue);
    final priceOnly = find.byKey(const Key('price-scale-price-only'));
    await tester.longPress(axis);
    await tester.pumpAndSettle();
    await tester.ensureVisible(priceOnly);
    await tester.tap(priceOnly);
    await tester.pumpAndSettle();
    expect(identical(painter().candles, original), isTrue);
    expect(painter().viewport, beforeViewport);
    expect(find.byKey(const Key('chart-reset-price-scale')), findsNothing);
    await tester.longPress(axis);
    await tester.pumpAndSettle();
    expect(tester.widget<Semantics>(priceOnly).properties.toggled, isTrue);
    await tester.ensureVisible(priceOnly);
    await tester.tap(priceOnly);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chart-ohlc-readout')), findsOneWidget);
    final longTool = find.byKey(const Key('drawing-rail-favorite-longPosition'));
    expect(longTool, findsOneWidget);
    await tester.ensureVisible(longTool);
    await tester.tap(longTool);
    await tester.pumpAndSettle();
    expect(find.textContaining('مركز شراء: المس الشارت'), findsOneWidget);
    Offset sourcePoint(int index, double price) {
      final bounds = tester.getRect(chart);
      final v = painter().viewport as ChartViewport;
      final scale = painter().priceScale as ChartPriceScale;
      return Offset(bounds.left + v.chartX(index: index,
        candleCount: original.length as int, plotWidth: bounds.width - 61),
        bounds.top + scale.y(price));
    }
    // Keep actual touch targets inside the exposed plot: the first visible
    // columns can be covered by the floating drawing rail.
    final entryPoint = sourcePoint(84, 35080);
    expect(entryPoint.dx, greaterThan(tester.getRect(longTool).right));
    await tester.tapAt(entryPoint);
    await tester.pumpAndSettle();
    expect(find.text('حدد وقف الخسارة أسفل سعر الدخول'), findsOneWidget);
    await tester.tapAt(sourcePoint(88, 35070));
    await tester.pumpAndSettle();
    expect(find.text('حدد الهدف فوق سعر الدخول'), findsOneWidget);
    await tester.tapAt(sourcePoint(93, 35095));
    await tester.pumpAndSettle();
    final positions = painter().shortPositions as List;
    expect(positions.length, 1);
    expect(positions.single.isLong, isTrue);
    expect(positions.single.risk, closeTo(10, .001));
    expect(positions.single.reward, closeTo(15, .001));
    final timeAxis = find.byKey(const Key('chart-time-axis-gesture'));
    expect(timeAxis, findsOneWidget);
    final beforeRulerZoom = painter().viewport as ChartViewport;
    final rulerBounds = tester.getRect(timeAxis);
    await tester.dragFrom(Offset(rulerBounds.left + 90, rulerBounds.center.dy),
      const Offset(65, 0));
    await tester.pumpAndSettle();
    final afterRulerZoom = painter().viewport as ChartViewport;
    expect(afterRulerZoom.barWidth, greaterThan(beforeRulerZoom.barWidth));
    expect(identical(painter().candles, original), isTrue);
    expect(painter().shortPositions.single.entry, positions.single.entry);
    await tester.tapAt(Offset(rulerBounds.left + 90, rulerBounds.center.dy));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(Offset(rulerBounds.left + 90, rulerBounds.center.dy));
    await tester.pumpAndSettle();
    expect((painter().viewport as ChartViewport).barWidth, closeTo(10, 1e-9));
    Future<void> openHubAction(String action) async {
      if (find.byType(SnackBar).evaluate().isNotEmpty) {
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      }
      final hub = find.byTooltip('محور التحليل');
      await tester.ensureVisible(hub);
      await tester.pumpAndSettle();
      await tester.tap(hub);
      await tester.pumpAndSettle();
      final tree = find.byKey(Key('analysis-action-$action'));
      await tester.ensureVisible(tree);
      await tester.tap(tree);
      await tester.pumpAndSettle();
    }
    Future<void> openTree() async {
      await openHubAction('objectTree');
      expect(find.byKey(const Key('drawing-workspace-save')), findsOneWidget);
    }
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-object-edit-2-0')));
    await tester.pumpAndSettle();
    final apply = find.byKey(const Key('drawing-exact-price-apply'));
    await tester.enterText(find.byKey(const Key('drawing-exact-price-1')), '35100');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('drawing-exact-price-1')), '35070.123456789');
    await tester.enterText(find.byKey(const Key('drawing-exact-price-0')), '35080.123456789');
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(painter().shortPositions.single.entry, 35080.123456789);
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-workspace-save')));
    await tester.pumpAndSettle();
    // The save confirmation snackbar occupies the toolbar for two seconds.
    expect(find.text('حُفظت نسخة محلية من الرسومات'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-object-delete-2-0')));
    await tester.pumpAndSettle();
    expect(painter().shortPositions, isEmpty);
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-workspace-restore')));
    await tester.pumpAndSettle();
    expect(painter().shortPositions.single.entry, 35080.123456789);
    expect(painter().shortPositions.single.isLong, isTrue);
    expect(painter().shortPositions.single.startIndex, positions.single.startIndex);
    // The legacy primary actions must not restore/overwrite a different
    // snapshot than the one that was pending when the user confirmed.
    const storage = FlutterSecureStorage();
    final workspace = (await storage.readAll()).entries.singleWhere(
      (entry) => entry.key.startsWith('tradelab-drawing-workspace-v1-'),
    );
    for (final action in ['save', 'restore']) {
      await openTree();
      await tester.tap(find.byKey(Key('drawing-workspace-$action')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await storage.write(key: workspace.key, value: 'newer record');
      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();
      expect(find.text('تغيّرت النسخة المحلية. افتح قائمة النسخ من جديد.'),
        findsOneWidget);
      expect(await storage.read(key: workspace.key), 'newer record');
      expect(painter().shortPositions.single.entry, 35080.123456789);
      await storage.write(key: workspace.key, value: workspace.value);
    }
    Future<void> openSlots() async {
      await openTree();
      await tester.tap(find.byKey(const Key('drawing-workspace-recovery')));
      await tester.pumpAndSettle();
    }
    final recovery = find.byKey(const Key('drawing-slot-state-recovery'));
    final restoreRecovery = find.byKey(const Key('drawing-slot-restore-recovery'));
    await openSlots();
    expect(tester.widget<Text>(recovery).data, 'لا توجد نسخة محفوظة');
    expect(tester.widget<TextButton>(restoreRecovery).onPressed, isNull);
    final saveRecovery = find.byKey(const Key('drawing-slot-save-recovery'));
    await tester.ensureVisible(saveRecovery);
    await tester.tap(saveRecovery);
    await tester.pumpAndSettle();
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-object-delete-2-0')));
    await tester.pumpAndSettle();
    expect(painter().shortPositions, isEmpty);
    await openSlots();
    expect(tester.widget<Text>(recovery).data, contains('1 مراكز'));
    await tester.ensureVisible(restoreRecovery);
    await tester.tap(restoreRecovery);
    await tester.pumpAndSettle();
    expect(painter().shortPositions.single.entry, 35080.123456789);
    await openTree();
    await tester.tap(find.byKey(const Key('drawing-object-2-0')));
    await tester.pumpAndSettle();
    expect(painter().selectedShort, 0);
    await openHubAction('saveLayout');
    await tester.enterText(find.byKey(const Key('chart-preset-name')), 'Gold test');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-preset-name-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('حُفظ القالب محليًا'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    final type = find.byTooltip('نوع الشموع');
    await tester.ensureVisible(type);
    await tester.pumpAndSettle();
    await tester.tap(type);
    await tester.pumpAndSettle();
    final line = find.byKey(const Key('chart-kind-line'));
    await tester.ensureVisible(line);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(painter().kind, ChartKind.line);
    await openHubAction('openLayout');
    await tester.tap(find.byKey(const Key('chart-preset-item-Gold test')));
    await tester.pumpAndSettle();
    expect(painter().kind, ChartKind.candles);
    expect((painter().priceScale as ChartPriceScale).inverted, isTrue);
    expect(identical(painter().candles, original), isTrue);
    expect(painter().shortPositions.single.entry, 35080.123456789);
    // The scenario's animations advance the same fake clock as the 30-second
    // poll. No drawing or layout action may cause additional history loads.
    final expectedPolls = tester.binding.clock.now().difference(mountedAt)
        .inSeconds ~/ 30;
    expect(expectedPolls, greaterThan(0));
    expect(historyRequests, 1 + expectedPolls);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closed Binance refresh works without alerts and recovers without clearing history', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var requests = 0, count = 3;
    var fail = false;
    var disconnectedLatest = false;
    final pageEnds = <int>[];
    const base = 1700000000000;
    const minute = 60000;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]',200);
      requests++;
      if (fail) return http.Response('unavailable',503);
      final end = request.url.queryParameters['endTime'];
      if (end != null) pageEnds.add(int.parse(end));
      final selected = end != null ? [4, 5, 6] : disconnectedLatest
          ? [7, 8] : List.generate(count, (i) => i);
      return http.Response(jsonEncode(selected.map((i) {
        final t = base + i * minute;
        return [t, '35000','35200','34700','${35100 + i}','1',t + minute - 1];
      }).toList()),200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller:controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')),'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(
      of:chart,matching:find.byType(CustomPaint)).first).painter;
    expect(painter().candles.length,3);
    expect(requests,1);
    count = 4;
    await tester.pump(const Duration(seconds:31));
    await tester.pumpAndSettle();
    expect(requests,2);
    expect(painter().candles.length,4);
    fail = true;
    await tester.pump(const Duration(seconds:30));
    await tester.pumpAndSettle();
    expect(requests,3);
    expect(find.byKey(const Key('chart-refresh-warning')),findsOneWidget);
    expect(painter().candles.length,4);
    fail = false;
    count = 5;
    await tester.tap(find.text('إعادة الاتصال'));
    await tester.pumpAndSettle();
    expect(requests,4);
    expect(find.byKey(const Key('chart-refresh-warning')),findsNothing);
    expect(painter().candles.length,5);
    // Returning to the foreground must refresh immediately, while background
    // timers must not make provider requests.
    count=6;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds:31));
    expect(requests,4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(requests,5);
    expect(painter().candles.length,6);
    disconnectedLatest = true;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(requests,7);
    expect(pageEnds, [base + 7 * minute - 1],
      reason: 'The previous Binance candle closes exactly at this inclusive API cutoff');
    expect(painter().candles.length,9);
    expect(painter().candles[6].close,35106,
      reason: 'The seam candle must be the real provider value, not a gap or fill');
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')),findsOneWidget);
    count=7;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds:31));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();await tester.pumpAndSettle();
    expect(requests,7,reason:'Resume must never fetch into Replay');
    expect(tester.takeException(),isNull);
  });

  testWidgets('comparison and price alert pages execute with verified source fixtures',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var btcRequests = 0, ethRequests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      final eth = request.url.queryParameters['symbol'] == 'ETHUSDT';
      if (eth) { ethRequests++; } else { btcRequests++; }
      final p = eth ? 2000 : 35000;
      return http.Response(jsonEncode(List.generate(3, (i) {
        final time = 1700000000000 + i * 60000;
        return [time, '${p + i * 10}', '${p + i * 10 + 20}',
          '${p + i * 10 - 5}', '${p + i * 10 + 5}', '1', time + 59999];
      })), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    Future<void> open(String action) async {
      await tester.tap(find.byTooltip('محور التحليل'));
      await tester.pumpAndSettle();
      final tile = find.byKey(Key('analysis-action-$action'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }
    await open('compare');
    await tester.tap(find.byKey(const Key('compare-symbol-ETHUSDT')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compare-chart-gesture')), findsOneWidget);
    expect(find.byKey(const Key('compare-range')), findsOneWidget);
    expect(ethRequests, 1);
    expect(btcRequests, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await open('alerts');
    await tester.enterText(find.byKey(const Key('price-alert-target')), '35010');
    await tester.tap(find.byKey(const Key('price-alert-arm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('price-alert-1')), findsOneWidget);
    expect(find.text('مسلّح · ينتظر إغلاقًا جديدًا'), findsOneWidget);
    await tester.tap(find.byKey(const Key('price-alert-state-1')));
    await tester.pumpAndSettle();
    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    await tester.tap(find.byKey(const Key('price-alert-state-1')));
    await tester.pumpAndSettle();
    expect(find.text('مسلّح · ينتظر إغلاقًا جديدًا'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('شموع Binance'), findsOneWidget);
    final chart = find.byKey(const Key('chart-gesture-area'));
    final dynamic painter = tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    expect(painter.alertLevels, [35010.0]);
    final stored = await const FlutterSecureStorage().read(key: 'tradelab-price-alerts-v1');
    expect(stored, contains('35010'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pick exact Replay start on the price chart without revealing future bars',
      (tester) async {
    var requests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      requests++;
      return http.Response(jsonEncode(List.generate(100, (i) {
        final time = DateTime.utc(2026,1,1).millisecondsSinceEpoch + i * 900000;
        final price = 35000 + i;
        return [time, '$price', '${price + 4}', '${price - 2}', '${price + 1}',
          '1', time + 899999];
      })), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();

    final button = find.byTooltip('اختيار بداية Replay من الشارت');
    final picker = find.byKey(const Key('replay-anchor-picker'));
    final active = find.byKey(const Key('replay-play-pause'));
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    List<dynamic> displayed() => painter().candles as List<dynamic>;
    Offset onBar(int index) {
      final bounds = tester.getRect(chart);
      final viewport = painter().viewport as ChartViewport;
      return Offset(bounds.left + viewport.chartX(index: index,
        candleCount: displayed().length, plotWidth: bounds.width - 61),
        bounds.center.dy);
    }
    Future<void> arm() async {
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(picker, findsOneWidget);
    }
    final loaded = displayed();
    expect(loaded.length, 100);
    await arm();
    await tester.tap(find.byKey(const Key('replay-anchor-cancel')));
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(active, findsNothing);

    await arm();
    final bounds = tester.getRect(chart);
    await tester.tapAt(Offset(bounds.right - 65, bounds.center.dy));
    await tester.pumpAndSettle();
    expect(picker, findsOneWidget, reason: 'Empty space cannot start Replay');
    await tester.tapAt(onBar(99));
    await tester.pumpAndSettle();
    expect(picker, findsOneWidget, reason: 'One future candle must remain');
    expect(find.text('اختر شمعة أقدم ليتبقى ما يمكن تشغيله.'), findsOneWidget);
    expect(active, findsNothing);
    await tester.tapAt(onBar(85));
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(active, findsOneWidget);
    expect(displayed().length, 86);
    expect(displayed().last, same(loaded[85]));
    expect(displayed(), isNot(contains(loaded[86])));
    await tester.tap(find.byTooltip('تقدم شمعة'));
    await tester.pumpAndSettle();
    expect(displayed().length, 87);
    expect(displayed().last, same(loaded[86]));
    final reselect = find.byKey(const Key('replay-pick-in-session'));
    await tester.tap(reselect);
    await tester.pumpAndSettle();
    expect(find.text('المس شمعة ظاهرة لتعود إليها.'), findsOneWidget);
    await tester.tapAt(onBar(81));
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(active, findsOneWidget);
    expect(displayed().length, 82);
    expect(displayed().last, same(loaded[81]));
    expect(displayed(), isNot(contains(loaded[82])));
    expect((painter().viewport as ChartViewport).scrollBars, 0);
    final more = find.byKey(const Key('replay-options'));
    final timeOption = find.byKey(const Key('replay-start-at-time'));
    final timeInput = find.byKey(const Key('replay-time-input'));
    final previewTime = find.byKey(const Key('replay-time-preview'));
    final confirmTime = find.byKey(const Key('replay-time-confirm'));
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(timeOption);
    await tester.pumpAndSettle();
    await tester.enterText(timeInput, '2026-01-01 22:00');
    await tester.tap(previewTime);
    await tester.pumpAndSettle();
    expect(find.text('الوقت خارج الشموع الظاهرة المتاحة للاختيار.'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmTime).onPressed, isNull);
    expect(displayed().length, 82);
    await tester.tap(find.byKey(const Key('replay-time-first')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-time-observed')), findsOneWidget);
    expect(displayed().length, 82);
    await tester.enterText(timeInput, '2026-01-01 19:52');
    await tester.tap(previewTime);
    await tester.pumpAndSettle();
    final observed = tester.widget<Text>(find.byKey(const Key('replay-time-observed')));
    expect(observed.data, '2026-01-01 19:45');
    expect(displayed().length, 82, reason: 'Preview does not move the cutoff');
    await tester.tap(confirmTime);
    await tester.pumpAndSettle();
    expect(displayed().length, 80);
    expect(displayed().last, same(loaded[79]));
    await tester.tap(more);
    await tester.pumpAndSettle();
    final randomStart = find.byKey(const Key('replay-random-start'));
    expect(tester.widget<ListTile>(randomStart).enabled, isTrue);
    await tester.tap(randomStart);
    await tester.pumpAndSettle();
    final randomCut = displayed().length;
    expect(randomCut, inInclusiveRange(1, 79));
    expect(displayed().last, same(loaded[randomCut - 1]));
    expect(displayed(), isNot(contains(loaded[randomCut])));
    final exit = find.byTooltip('إغلاق Replay');
    await tester.ensureVisible(exit);
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(displayed().length, 100);
    expect(picker, findsNothing);
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('start Replay from live chart by Sana’a time at compact width',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'tradelab-chart-symbol-settings-v1':
        const ChartSymbolSettings(timeZone: ChartTimeZone.sanaa).encode(),
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var requests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      requests++;
      return bars(60000, 100, omitIndex: 40);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();

    final go = find.byTooltip('الانتقال إلى تاريخ');
    final chart = find.byKey(const Key('chart-gesture-area'));
    final live = find.byKey(const Key('replay-play-pause'));
    final pick = find.byKey(const Key('chart-go-replay-at-time'));
    final input = find.byKey(const Key('replay-time-input'));
    final confirm = find.byKey(const Key('replay-time-confirm'));
    final preview = find.byKey(const Key('replay-time-preview'));
    List<dynamic> candles() => (tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter as dynamic)
      .candles as List<dynamic>;
    Future<void> openTimeStart() async {
      await tester.ensureVisible(go);
      await tester.tap(go);
      await tester.pumpAndSettle();
      await tester.ensureVisible(pick);
      await tester.tap(pick);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chart-input-clock')));
      await tester.pumpAndSettle();
    }
    final initial = candles();
    expect(initial.length, 99);
    await openTimeStart();
    await tester.enterText(input, '2026-01-01 04:39'); // Final closed bar.
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(candles().length, initial.length);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(live, findsNothing);

    await openTimeStart();
    await tester.enterText(input, '٢٠٢٦-٠١-٠١ ٠٣:٤٠'); // Missing 00:40 UTC.
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-time-snapped')), findsOneWidget);
    expect(find.text('2026-01-01 03:39'), findsOneWidget);
    expect(find.text('2026-01-01 00:39 UTC'), findsOneWidget);
    expect(find.byKey(const Key('replay-time-close')), findsOneWidget);
    expect(live, findsNothing);
    expect(candles().length, initial.length);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(live, findsOneWidget);
    expect(candles().length, 40);
    expect(candles().last, same(initial[39]));
    expect(candles(), isNot(contains(initial[40])));
    await tester.tap(find.byTooltip('تقدم شمعة'));
    await tester.pumpAndSettle();
    expect(candles().length, 41);
    expect(candles().last, same(initial[40]));
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('analysis hub retains Binance candles and starts Replay without refetch',
      (tester) async {
    var historyRequests = 0;
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      historyRequests++;
      return http.Response(jsonEncode([
        [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
        [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
      ]), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    expect(historyRequests, 1);
    expect(find.text('شموع Binance'), findsOneWidget);
    final chart = find.byKey(const Key('chart-gesture-area'));
    expect(chart, findsOneWidget);

    for (var index = 0; index < 2; index++) {
      await tester.tap(find.byTooltip('محور التحليل'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('analysis-hub-sheet')), findsOneWidget);
      expect(chart, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(chart, findsOneWidget);
      expect(historyRequests, 1);
    }

    await tester.tap(find.byTooltip('محور التحليل'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('analysis-action-replay')));
    await tester.tap(find.byKey(const Key('analysis-action-replay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    expect(chart, findsOneWidget);
    expect(historyRequests, 1);
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsNothing);
    expect(historyRequests, 1);
    expect(tester.takeException(), isNull);
  });
}
