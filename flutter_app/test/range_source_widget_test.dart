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
  testWidgets(
      'verified BID jumps render once and final closed Range is replayable',
      (tester) async {
    const account = '887123498';
    FlutterSecureStorage.setMockInitialValues({
      'tradelab_flutter_ctrader_session': 'read-only-mock-session',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    int tickRequests = 0;
    final api = MarketApi(client: MockClient((request) async {
      final path = request.url.path;
      if (request.url.host == 'api.binance.com')
        return http.Response('[]', 200);
      expect(request.headers['authorization'], 'Bearer read-only-mock-session');
      final query = request.url.queryParameters;
      if (path == '/v1/ticks') {
        tickRequests++;
        final start = int.parse(query['from']!);
        return http.Response(
            jsonEncode({
              'accountId': account,
              'source': 'ctrader',
              'quoteType': 'bid',
              'symbolId': '42',
              'hasMore': false,
              'ticks': [
                {'timestamp': start, 'price': 2330.17},
                {'timestamp': start + 1, 'price': 2337.17},
                for (var i = 1; i <= 11; i++)
                  {'timestamp': start + i + 1, 'price': 2337.17 + i},
              ],
            }),
            200);
      }
      return http.Response(
          jsonEncode(switch (path) {
            '/v1/accounts' => {
                'accounts': [
                  {'accountId': account, 'broker': 'Mock BID', 'isLive': false},
                ]
              },
            '/v1/symbols' => {
                'accountId': account,
                'symbols': [
                  {'symbolName': 'XAUUSD', 'symbolId': 42},
                ]
              },
            '/v1/symbol-detail' => {
                'accountId': account,
                'symbolId': '42',
                'source': 'ctrader',
                'digits': 2
              },
            '/v1/candles' => {
                'accountId': account,
                'symbolId': '42',
                'source': 'ctrader',
                'period': query['period'],
                'hasMore': false,
                'candles': []
              },
            _ => throw StateError('Unexpected request: $path'),
          }),
          200);
    }));
    final controller = MarketController(api: api);
    addTearDown(controller.dispose);
    await controller.initialize(enableDeepLinks: false);
    expect(controller.ctraderConnected, isTrue);

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('نوع الشموع'));
    await tester.pumpAndSettle();
    final range = find.byKey(const Key('chart-kind-range'));
    await tester.scrollUntilVisible(range, 160,
        scrollable: find.descendant(
            of: find.byKey(const Key('chart-type-grid')),
            matching: find.byType(Scrollable)));
    await tester.tap(range);
    await tester.pumpAndSettle();
    await tester.tap(find.text('100'));
    await tester.pumpAndSettle();

    expect(tickRequests, 1,
        reason: 'The first verified interval has 12 closed bars');
    List<TradeCandle> candles() {
      final dynamic painter = tester
          .widget<CustomPaint>(find
              .descendant(
                of: find.byKey(const Key('chart-gesture-area')),
                matching: find.byType(CustomPaint),
              )
              .first)
          .painter;
      return painter.candles as List<TradeCandle>;
    }

    expect(candles(), hasLength(12));
    expect(candles().first.open, 2330.17);
    expect(candles().first.close, 2337.17);
    expect(candles().last.close, 2348.17);

    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    final advance = find.byTooltip('تقدم شمعة');
    final steps = 12 - candles().length;
    for (var i = 0; i < steps; i++) {
      await tester.tap(advance);
      await tester.pumpAndSettle();
    }
    expect(candles(), hasLength(12));
    expect(candles().last.close, 2348.17,
        reason:
            'The last genuine closed bar must not be mistaken for a projection');
    expect(tester.takeException(), isNull);
  });
}
