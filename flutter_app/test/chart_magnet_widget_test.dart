import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_drawing_workspace.dart';
import 'package:tradelab_flutter/chart/chart_price_rectangle.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/main.dart';

void main() {
  testWidgets('Replay drawings retain snapped prices and exact anchors after leaving and saving',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final start = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    var otherFrameRequests = 0;
    final controller = MarketController(api: MarketApi(
      client: MockClient((request) async {
        if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
        if (request.url.queryParameters['interval'] != '1m') {
          otherFrameRequests++;
          return http.Response('[]', 200);
        }
        return http.Response(jsonEncode([
          for (var i = 0; i < 30; i++)
            [start + i * 60000, '100', '110', '90', '104', '1',
              start + (i + 1) * 60000 - 1],
        ]), 200);
      }),
    ));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> mount() async {
      await tester.pumpWidget(TradeLabApp(controller: controller));
      await tester.pumpAndSettle();
    }
    Future<void> tool(String term, Key key) async {
      final toolbar = find.byKey(const Key('chart-reference-toolbar'));
      final action = find.descendant(of: toolbar,
        matching: find.byTooltip('أدوات الرسم'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final category = find.byKey(Key(term != 'مغناطيس'
          ? 'drawing-category-trend' : 'drawing-category-tools'));
      await tester.ensureVisible(category);
      await tester.tap(category);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('drawing-tools-search')), term);
      await tester.pumpAndSettle();
      final item = find.byKey(key);
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    Future<void> openMagnet() => tool(
      'مغناطيس', const Key('drawing-general-magnet'));
    Semantics selection(String mode) => tester.widget<Semantics>(
      find.byKey(Key('chart-magnet-selection-$mode')));
    await mount();
    await openMagnet();
    expect(selection('off').properties.selected, isTrue);
    await tester.tap(find.byKey(const Key('chart-magnet-strong')));
    await tester.pumpAndSettle();
    expect(await const FlutterSecureStorage().read(key: 'tradelab-drawing-magnet-v1'),
      'strong');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await mount();
    await openMagnet();
    expect(selection('strong').properties.selected, isTrue);
    await tester.tap(find.byKey(const Key('chart-magnet-strong')));
    await tester.pumpAndSettle();

    final symbol = find.byKey(const Key('symbol-picker'));
    await tester.ensureVisible(symbol);
    await tester.tap(symbol);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    final rail = find.byKey(const Key('chart-drawing-rail'));
    final pinnedMagnet = find.byKey(const Key('drawing-rail-magnet'));
    expect(tester.getSize(rail).width, 48);
    expect(pinnedMagnet.hitTestable(), findsOneWidget);
    expect(tester.getSize(pinnedMagnet).height, greaterThanOrEqualTo(48));
    expect(find.descendant(of: pinnedMagnet, matching: find.text('مغناطيس')),
      findsOneWidget);
    await tester.tap(pinnedMagnet);
    await tester.pumpAndSettle();
    expect(selection('strong').properties.selected, isTrue);
    await tester.tap(find.byKey(const Key('chart-magnet-strong')));
    await tester.pumpAndSettle();
    final replay = find.byTooltip('تشغيل Replay داخل الشارت');
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(
      of: chart, matching: find.byType(CustomPaint)).first).painter;
    Offset onBar(double price, {int fromRight = 4}) {
      final bounds = tester.getRect(chart);
      final count = (painter().candles as List<TradeCandle>).length;
      final x = (painter().viewport as ChartViewport).chartX(
        index: count - fromRight, candleCount: count, plotWidth: bounds.width - 61);
      return bounds.topLeft + Offset(x, (painter().priceScale as ChartPriceScale).y(price));
    }
    List<double> levels() => painter().levels as List<double>;
    Future<void> toolbar(Finder action) async {
      final control = find.descendant(
        of: find.byKey(const Key('chart-reference-toolbar')),
        matching: action,
      );
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    // The redo stack still belongs to 1m after undo hides every drawing.
    await toolbar(replay);
    await tool('خط أفقي', const Key('drawing-tool-horizontal'));
    await tester.tapAt(onBar(101.2));
    await tester.pumpAndSettle();
    await toolbar(find.byTooltip('تراجع'));
    expect(levels(), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await toolbar(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-timeframe-5m')));
    await tester.pumpAndSettle();
    expect(otherFrameRequests, 0);
    expect(find.textContaining('اخرج من Replay أولًا'), findsOneWidget);
    expect(painter().candles.length, 15);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final exit = find.byTooltip('إغلاق Replay');
    await toolbar(exit);
    expect(levels(), isEmpty);

    // An existing analysis level must stay out of the historical exercise.
    expect(painter().candles.length, 30);
    await tool('خط أفقي', const Key('drawing-tool-horizontal'));
    await tester.tapAt(onBar(90.5));
    await tester.pumpAndSettle();
    expect(levels(), [90]);
    await toolbar(replay);
    expect(levels(), isEmpty);

    await tool('خط أفقي', const Key('drawing-tool-horizontal'));
    expect(painter().candles.length, 15);
    await tester.tapAt(onBar(101.2));
    await tester.pumpAndSettle();
    expect(levels(), [100]);
    final startDrag = onBar(100);
    final gesture = await tester.startGesture(startDrag);
    await gesture.moveBy(const Offset(0, -5));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -9));
    await tester.pump();
    await gesture.moveTo(onBar(109.8));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(levels(), [110]);

    await tool('مستطيل', const Key('drawing-tool-priceRectangle'));
    await tester.tapAt(onBar(90.5, fromRight: 10));
    await tester.pumpAndSettle();
    await tester.tapAt(onBar(104.6));
    await tester.pumpAndSettle();
    ChartPriceRectanglePainter rectangleLayer() => tester.widget<CustomPaint>(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is ChartPriceRectanglePainter,
      ),
    ).painter! as ChartPriceRectanglePainter;
    expect(rectangleLayer().drawings.single.upper, 104);
    expect(rectangleLayer().drawings.single.lower, 90);
    final top = onBar(104, fromRight: 7);
    final handle = await tester.startGesture(top);
    await handle.moveBy(const Offset(0, -4));
    await tester.pump();
    await handle.moveBy(const Offset(0, -9));
    await tester.pump();
    await handle.moveTo(onBar(109.8, fromRight: 7));
    await tester.pump();
    await handle.up();
    await tester.pumpAndSettle();
    expect(rectangleLayer().drawings.single.upper, 110);
    expect(rectangleLayer().drawings.single.lower, 90);
    expect(painter().candles.length, 15);
    final drawn = rectangleLayer().drawings.single;
    final startIndex = drawn.startIndex, endIndex = drawn.endIndex;
    await toolbar(exit);
    expect(painter().candles.length, 30);
    expect(levels(), [90, 110]);
    expect(rectangleLayer().drawings.single.startIndex, startIndex);
    expect(rectangleLayer().drawings.single.endIndex, endIndex);
    expect(rectangleLayer().drawings.single.upper, 110);
    expect(rectangleLayer().drawings.single.lower, 90);

    await toolbar(find.byTooltip('تراجع'));
    expect(levels(), [90]);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is CustomPaint &&
            w.painter is ChartPriceRectanglePainter &&
            (w.painter as ChartPriceRectanglePainter).drawings.isNotEmpty,
      ),
      findsNothing,
    );
    await toolbar(find.byTooltip('إعادة الرسم'));
    expect(levels(), [90, 110]);

    await toolbar(find.byTooltip('شجرة الكائنات'));
    await tester.tap(find.byKey(const Key('drawing-workspace-save')));
    await tester.pumpAndSettle();
    final key = ChartDrawingWorkspace.storageKey(
      provider: 'binance',
      symbol: 'BTCUSDT',
      timeframe: '1m',
    );
    final times = List.generate(30, (i) => start + i * 60000);
    final raw = await const FlutterSecureStorage().read(key: key);
    expect(raw, isNotNull);
    final saved = ChartDrawingWorkspace.decode(raw!, times, scope: key);
    expect(saved.$1.map((level) => level.price), [90, 110]);
    expect(saved.$4.single.startIndex, startIndex);
    expect(saved.$4.single.endIndex, endIndex);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Re-entering Replay isolates the merged drawings again.
    await toolbar(replay);
    expect(levels(), isEmpty);
    expect(painter().candles.length, 15);
    await toolbar(exit);
    expect(levels(), [90, 110]);
    expect(rectangleLayer().drawings.single.endIndex, endIndex);
    expect(tester.takeException(), isNull);
  });
}
