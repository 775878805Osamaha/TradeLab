import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('verified Binance candles enable Replay training in same chart',
      (tester) async {
    // Reuse the fixed, known-good Binance fixture from widget_test.dart,
    // which already proves the real chart and Replay entry point work.
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode([
        [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
        [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
        [1700001800000, '35250', '35400', '35100', '35300', '1', 1700002699999],
        [1700002700000, '35300', '35500', '35200', '35400', '1', 1700003599999],
      ]), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    // This matches the already-passing Binance chart widget test. Keep
    // SQLite FFI inactive until the real market-data chart has initialized.
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('symbol-picker')), findsOneWidget);
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    // Stop waiting once verified broker bars have actually been rendered.
    // A bounded readiness check produces a specific failure instead of
    // ever waiting for unrelated refresh animations to settle.
    for (var attempt = 0;
        attempt < 40 &&
            find.byKey(const Key('chart-source-empty')).evaluate().isNotEmpty;
        attempt++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('شموع Binance'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsNothing,
        reason: 'Expected verified Binance candles before entering Replay');
    // Archive persistence is a separate concern. Activate FFI only after
    // the chart has finished source loading and is safe to enter Replay.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    expect(find.byKey(const Key('replay-speed-picker')), findsOneWidget);
    final bar = find.byKey(const Key('replay-compact-bar'));
    final more = find.byKey(const Key('replay-options'));
    final sheet = find.byKey(const Key('replay-options-sheet'));
    final order = find.byKey(const Key('replay-practice-order'));
    final chart = find.byKey(const Key('chart-gesture-area'));
    for (final width in [320.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).height, 49);
      for (final control in [
        find.byTooltip('رجوع شمعة'), find.byTooltip('تقدم شمعة'),
        find.byKey(const Key('replay-play-pause')),
        find.byKey(const Key('replay-speed-picker')),
        find.byKey(const Key('replay-pick-in-session')), more,
      ]) {
        final rect = tester.getRect(control);
        final toolbar = tester.getRect(bar);
        expect(rect.left, greaterThanOrEqualTo(toolbar.left));
        expect(rect.right, lessThanOrEqualTo(toolbar.right));
        expect(rect.size.shortestSide, greaterThanOrEqualTo(44));
      }
      expect(order, findsNothing);
      expect(tester.takeException(), isNull);
    }
    final speed = find.byKey(const Key('replay-speed-picker'));
    await tester.tap(speed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: speed, matching: find.text('2×')), findsOneWidget);
    final chartHeight = tester.getSize(chart).height;
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(tester.getSize(chart).height, chartHeight);
    expect(find.byKey(const Key('replay-position-slider')), findsOneWidget);
    await tester.tap(order);
    await tester.pumpAndSettle();
    expect(find.text('صفقة تدريب داخل Replay'), findsOneWidget);
    await tester.tap(find.byKey(const Key('replay-trade-confirm')));
    await tester.pumpAndSettle();

    final reselect = find.byKey(const Key('replay-pick-in-session'));
    await tester.tap(reselect);
    await tester.pumpAndSettle();
    final bounds = tester.getRect(chart);
    final dynamic painter = tester.widget<CustomPaint>(find.descendant(of: chart,
      matching: find.byType(CustomPaint)).first).painter;
    final viewport = painter.viewport as ChartViewport;
    final oldest = viewport.chartX(index: 0, candleCount: 2, plotWidth: bounds.width - 61);
    await tester.tapAt(Offset(bounds.left + oldest, bounds.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('هذه النقطة تسبق صفقات تدريب. اختر شمعة أحدث أو ابدأ جلسة جديدة.'),
      findsOneWidget);
    await tester.tap(find.byKey(const Key('replay-anchor-cancel')));
    await tester.pumpAndSettle();

    expect(find.textContaining('صفقاتي (1)'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.textContaining('صفقاتي (1)'), findsOneWidget);
    final random = tester.widget<ListTile>(find.byKey(const Key('replay-random-start')));
    expect(random.enabled, isFalse,
      reason: 'A trade at the current cutoff must not be rolled back by random selection.');
    expect(random.onTap, isNull);
    await tester.tap(find.byKey(const Key('replay-practice-list')));
    await tester.pumpAndSettle();
    expect(find.text('صفقات التدريب التاريخية'), findsOneWidget);
    expect(find.textContaining('مفتوحة'), findsWidgets);
    await tester.tap(find.text('إغلاق').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
