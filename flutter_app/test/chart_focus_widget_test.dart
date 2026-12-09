import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/main.dart';

void main() {
  for (final exitWithBack in [false, true]) {
    testWidgets('chart focus increases plot and preserves Replay (back: $exitWithBack)',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final start = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      var requests = 0;
      final controller = MarketController(api: MarketApi(
        client: MockClient((request) async {
          if (request.url.path != '/api/v3/klines') {
            return http.Response('[]', 200);
          }
          requests++;
          return http.Response(jsonEncode([
            for (var i = 0; i < 30; i++)
              [start + i * 60000, '${100 + i}', '${105 + i}', '${99 + i}',
                '${103 + i}', '1', start + (i + 1) * 60000 - 1],
          ]), 200);
        }),
      ));
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(TradeLabApp(controller: controller));
      await tester.pumpAndSettle();
      final headerReplay = find.byKey(const Key('chart-header-replay'));
      final headerFocus = find.byKey(const Key('chart-header-focus'));
      expect(headerReplay, findsNothing);
      expect(headerFocus, findsNothing);
      await tester.tap(find.byKey(const Key('symbol-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
      await tester.pumpAndSettle();
      expect(headerReplay.hitTestable(), findsOneWidget);
      expect(headerFocus.hitTestable(), findsOneWidget);
      for (final action in [headerReplay, headerFocus]) {
        expect(tester.getSize(action).width, greaterThanOrEqualTo(44));
        expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
      }
      await tester.tap(headerReplay);
      await tester.pumpAndSettle();
      final chart = find.byKey(const Key('chart-gesture-area'));
      final navigation = find.byType(NavigationBar);
      final enter = find.byKey(const Key('chart-enter-focus'));
      final exit = find.byKey(const Key('chart-exit-focus'));
      List<double> closes() {
        final dynamic painter = tester.widget<CustomPaint>(
          find.descendant(of: chart, matching: find.byType(CustomPaint)).first,
        ).painter;
        return (painter.candles as List<TradeCandle>).map((c) => c.close).toList();
      }

      final beforeHeight = tester.getSize(chart).height;
      final before = closes();
      final requestCount = requests;
      expect(before, hasLength(15));
      expect(navigation, findsOneWidget);
      if (exitWithBack) {
        await tester.ensureVisible(enter);
        await tester.tap(enter);
      } else {
        await tester.tap(headerFocus);
      }
      await tester.pumpAndSettle();
      expect(navigation, findsNothing);
      expect(exit.hitTestable(), findsOneWidget);
      expect(tester.getSize(chart).height, greaterThan(beforeHeight + 40));
      expect(closes(), before);
      expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
      if (exitWithBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(headerFocus);
      }
      await tester.pumpAndSettle();
      expect(navigation, findsOneWidget);
      expect(exit, findsNothing);
      expect(tester.getSize(chart).height, beforeHeight);
      expect(closes(), before);
      expect(requests, requestCount);
      await tester.tap(headerReplay);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('replay-play-pause')), findsNothing);
      expect(closes(), hasLength(30));
      expect(requests, requestCount);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('drawing rail visibility survives reopening the chart', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final controller = MarketController(api: MarketApi(
      client: MockClient((_) async => http.Response('[]', 200)),
    ));
    addTearDown(controller.dispose);
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('chart-toggle-drawing-rail'));
    expect(tester.widget<IconButton>(toggle).tooltip, 'طي شريط الرسم');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await const FlutterSecureStorage().read(
      key: 'tradelab-drawing-rail-expanded-v1'), 'false');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(toggle).tooltip, 'إظهار شريط الرسم');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(await const FlutterSecureStorage().read(
      key: 'tradelab-drawing-rail-expanded-v1'), 'true');
    expect(tester.takeException(), isNull);
  });

}
