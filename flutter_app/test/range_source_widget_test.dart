import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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
  testWidgets('Range polling advances only verified coverage and freezes in Replay',
    (tester) => _verifyRangeReplay(tester, hasProjection: true, refresh: true));
  for (final interruption in _Interruption.values) {
    testWidgets('in-flight Range suffix is discarded after ${interruption.name}',
      (tester) => _verifyRangeReplay(tester, hasProjection: true,
          interruption: interruption));
  }
}

enum _Interruption { replayRoundTrip, brokerSwitch }

Future<void> _verifyRangeReplay(WidgetTester tester,
    {required bool hasProjection, bool refresh = false,
      _Interruption? interruption}) async {
  const account = '887123498';
  const alternate = '887123499';
  final releaseOld = Completer<void>();
  FlutterSecureStorage.setMockInitialValues({
    'tradelab_flutter_ctrader_session': 'read-only-mock-session',
  });
  addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
  int tickRequests = 0;
  var clock = DateTime.utc(2026, 11, 30, 12);
  final windows = <(int, int)>[];
  final requests = <String>[];
  final badHeaders = <String>[];
  final api = MarketApi(client: _FixtureClient((request) async {
    final path = request.url.path;
    if (request.url.host == 'api.binance.com')
      return http.Response('[]', 200);
    final query = request.url.queryParameters;
    final requested = query['accountId'] ?? account;
    requests.add('${request.url.path}@$requested');
    if (request.headers['authorization'] != 'Bearer read-only-mock-session') {
      badHeaders.add('${request.url.path}@$requested');
      return http.Response('{}', 401);
    }
    if (path == '/v1/ticks') {
      tickRequests++;
      final start = int.parse(query['from']!);
      final end = int.parse(query['to']!);
      windows.add((start, end));
      final stale = interruption != null && requested == account &&
          tickRequests == 2;
      if (stale) await releaseOld.future;
      final initial = tickRequests == 1 || requested == alternate;
      final offset = requested == alternate ? 100 : 0;
      if (refresh && tickRequests == 3) return http.Response('{}', 503);
      return http.Response(
          jsonEncode({
            'accountId': requested,
            'source': 'ctrader',
            'quoteType': 'bid',
            'symbolId': '42',
            'hasMore': false,
            'ticks': [
              if (initial) ...[
                {'timestamp': start, 'price': 2330.17 + offset},
                {'timestamp': start + 1, 'price': 2337.17 + offset},
                for (var i = 1; i <= 11; i++)
                  {'timestamp': start + i + 1, 'price': 2337.17 + i + offset},
                if (hasProjection)
                  {'timestamp': start + 13, 'price': 2348.50 + offset},
              ],
              if (stale) {'timestamp': start, 'price': 9000.17},
              if ((refresh && tickRequests == 4) ||
                  (interruption == _Interruption.replayRoundTrip && !stale &&
                    tickRequests == 3)) ...[
                {'timestamp': start, 'price': 2349.17},
                {'timestamp': start, 'price': 2349.50},
              ],
            ],
          }),
          200);
    }
    return http.Response(
        jsonEncode(switch (path) {
          '/v1/accounts' => {
              'accounts': [
                {'accountId': account, 'broker': 'Mock BID', 'isLive': false},
                if (interruption == _Interruption.brokerSwitch)
                  {'accountId': alternate, 'broker': 'Other BID', 'isLive': false},
              ]
            },
          '/v1/symbols' => {
              'accountId': requested,
              'symbols': [
                {'symbolName': 'XAUUSD', 'symbolId': 42},
              ]
            },
          '/v1/symbol-detail' => {
              'accountId': requested,
              'symbolId': '42',
              'source': 'ctrader',
              'digits': 2
            },
          '/v1/candles' => {
              'accountId': requested,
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
  final controller = MarketController(api: api, clock: () => clock);
  addTearDown(controller.dispose);
  addTearDown(() => expect(badHeaders, isEmpty));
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

  Future<void> poll() async {
    clock = clock.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
  }

  if (interruption != null) {
    await poll();
    expect(tickRequests, 2);
    expect(candles().last.close, 2348.50);
    if (interruption == _Interruption.brokerSwitch) {
      controller.chooseAccount(alternate);
      expect(controller.accountId, alternate);
      await tester.pump();
      releaseOld.complete();
      await tester.pumpAndSettle();
      final visible = tester.widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data).whereType<String>().join(' | ');
      expect(requests, contains('/v1/ticks@$alternate'),
          reason: 'Requests: $requests. Visible chart: $visible');
      expect(tickRequests, 3);
      expect(candles().last.close, 2448.50,
          reason: 'A late quote from the first broker cannot draw on the second.');
    } else {
      await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('إغلاق Replay'));
      await tester.pumpAndSettle();
      releaseOld.complete();
      await tester.pumpAndSettle();
      expect(candles().last.close, 2348.50);
      await poll();
      expect(tickRequests, 3);
      expect(windows[2].$1, windows[1].$1,
          reason: 'An abandoned window must not advance the coverage cursor.');
      expect(candles()[12].close, 2349.17);
      expect(candles().last.close, 2349.50);
    }
    expect(tester.takeException(), isNull);
    return;
  }

  var closed = 12;
  var finalClosed = 2348.17;
  if (refresh) {
    final prior = candles().first;
    await poll(); // Confirmed window without any bids.
    expect(tickRequests, 2);
    expect(windows[1].$1, windows[0].$2 + 1);
    expect(candles().last.close, 2348.50);
    await poll(); // Failed request must not advance the checked boundary.
    expect(tickRequests, 3);
    expect(windows[2].$1, windows[1].$2 + 1);
    expect(find.byKey(const Key('chart-refresh-warning')), findsOneWidget);
    expect(candles().last.close, 2348.50);
    await poll();
    expect(tickRequests, 4);
    expect(windows[3].$1, windows[2].$1);
    expect(find.byKey(const Key('chart-refresh-warning')), findsNothing);
    expect(candles().first, same(prior));
    expect(candles(), hasLength(14));
    expect(candles()[12].close, 2349.17);
    expect(candles().last.close, 2349.50);
    expect(chartPainter().rangeProjectionIndex, 13);
    closed = 13;
    finalClosed = 2349.17;
  }

  await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
  await tester.pumpAndSettle();
  expect(chartPainter().rangeProjectionIndex, isNull);
  expect(find.textContaining('آخر شمعة قيد التكوين'), findsNothing);
  if (refresh) {
    final replayCount = candles().length;
    clock = clock.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(tickRequests, 4);
    expect(candles(), hasLength(replayCount));
  }
  final advance = find.byTooltip('تقدم شمعة');
  final steps = closed - candles().length;
  for (var i = 0; i < steps; i++) {
    await tester.tap(advance);
    await tester.pumpAndSettle();
  }
  expect(candles(), hasLength(closed));
  expect(candles().last.close, finalClosed,
      reason:
          'The last genuine closed bar must not be mistaken for a projection');
  expect(tester.takeException(), isNull);
}

// Respond independently to concurrent read-only requests. An intentionally
// delayed quote response must not serialize unrelated account metadata reads.
class _FixtureClient extends http.BaseClient {
  _FixtureClient(this.respond);
  final Future<http.Response> Function(http.BaseRequest) respond;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    request.finalize();
    final response = await respond(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }
}
