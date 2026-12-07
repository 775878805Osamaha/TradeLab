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
  for (final hasProjection in [false, true]) {
    testWidgets(
      'BID jump and final closed Range in Replay (projection: $hasProjection)',
      (tester) => _verifyRangeReplay(tester, hasProjection: hasProjection),
    );
  }
}

Future<void> _verifyRangeReplay(WidgetTester tester,
    {required bool hasProjection}) async {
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
              if (hasProjection)
                {'timestamp': start + 13, 'price': 2348.50},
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
  dynamic chartPainter() => tester
        .widget<CustomPaint>(find
            .descendant(
              of: find.byKey(const Key('chart-gesture-area')),
              matching: find.byType(CustomPaint),
            )
            .first)
        .painter;
  List<TradeCandle> candles() =>
      chartPainter().candles as List<TradeCandle>;

  expect(candles(), hasLength(hasProjection ? 13 : 12));
  expect(chartPainter().rangeProjectionIndex, hasProjection ? 12 : null);
  expect(find.textContaining('آخر شمعة قيد التكوين'),
      hasProjection ? findsOneWidget : findsNothing);
  expect(candles().first.open, 2330.17);
  expect(candles().first.close, 2337.17);
  expect(candles().last.close, hasProjection ? 2348.50 : 2348.17);

  await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
  await tester.pumpAndSettle();
  expect(chartPainter().rangeProjectionIndex, isNull);
  expect(find.textContaining('آخر شمعة قيد التكوين'), findsNothing);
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
}
