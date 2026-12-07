import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('selected cTrader live broker survives app restart and account reorder',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    const storage = FlutterSecureStorage();
    await storage.write(
      key: 'tradelab_flutter_ctrader_session',
      value: 'session-test-only',
    );
    var reordered = false;
    MarketController buildController() {
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/accounts');
        final accounts = [
          {'accountId': '101', 'broker': 'Demo Broker', 'isLive': false},
          {'accountId': '202', 'broker': 'Gold Live Broker', 'isLive': true},
        ];
        return http.Response(jsonEncode({
          'accounts': reordered ? accounts.reversed.toList() : accounts,
        }), 200);
      });
      return MarketController(
        storage: storage, api: MarketApi(client: client),
      );
    }

    final first = buildController();
    await first.initialize(enableDeepLinks: false);
    expect(first.accountId, '101');
    first.chooseAccount('202');
    expect(first.accountId, '202');
    // Asynchronous secure storage write must complete before restart.
    await Future<void>.delayed(const Duration(milliseconds: 15));
    first.dispose();

    reordered = true;
    final reopened = buildController();
    await reopened.initialize(enableDeepLinks: false);
    expect(reopened.accountId, '202');
    expect(reopened.accounts.first.id, '202');
    expect(reopened.accounts.first.isLive, isTrue);
    await reopened.disconnect();
    expect(await storage.read(
      key: 'tradelab_flutter_ctrader_selected_account',
    ), isNull);
    reopened.dispose();
  });

  test('pending cTrader prices, ticks, bars and precision cannot cross A→B→A',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'tradelab_flutter_ctrader_session': 'scope-test',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final allStarted = Completer<void>();
    final release = Completer<void>();
    var holding = true;
    final pendingCounts = <String, int>{};
    final api = MarketApi(client: MockClient((request) async {
      final q = request.url.queryParameters;
      final path = request.url.path;
      if (path == '/v1/accounts') {
        return _response({'accounts': [
          {'accountId': '101', 'broker': 'A', 'isLive': false},
          {'accountId': '202', 'broker': 'B', 'isLive': false},
        ]});
      }
      final account = q['accountId']!;
      if (path == '/v1/symbols') {
        return _response({'accountId': account, 'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]});
      }
      if (holding) {
        pendingCounts.update(path, (n) => n + 1, ifAbsent: () => 1);
        if (pendingCounts.values.fold(0, (sum, n) => sum + n) == 6) {
          allStarted.complete();
        }
        await release.future;
      }
      final identity = {'accountId': account, 'symbolId': '42',
        'source': 'ctrader'};
      return _response(switch (path) {
        '/v1/candles' => {...identity, 'period': q['period'],
          'hasMore': false, 'candles': []},
        '/v1/ticks' => {...identity, 'quoteType': 'bid',
          'hasMore': false, 'ticks': []},
        '/v1/symbol-detail' => {...identity, 'digits': 2},
        '/v1/spot' => {...identity, 'bid': 2000.25,
          'ask': 2000.30, 'timestamp': DateTime.now().millisecondsSinceEpoch},
        _ => throw StateError('Unexpected endpoint: $path'),
      });
    }));
    final controller = MarketController(api: api);
    addTearDown(controller.dispose);
    await controller.initialize(enableDeepLinks: false);
    final symbol = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final requests = [
      controller.history(symbol, '1h'),
      controller.closedCandlesSince(symbol, '1h', now - 7200000),
      controller.rangeTicks(symbol),
      controller.rangeTicksBetween(symbol, fromMs: now - 100, toMs: now),
      controller.pointSize(symbol),
      controller.paperQuote(symbol),
    ];
    final rejected = Future.wait(requests.map((request) => expectLater(
      request, throwsA(isA<MarketDataException>().having(
        (e) => e.message, 'scope', contains('تغيّرت جلسة أو حساب cTrader'))),
    )));
    await allStarted.future.timeout(const Duration(seconds: 3));
    final scopeA = controller.ctraderScope;
    controller.chooseAccount('101');
    expect(controller.ctraderScope, scopeA, reason: 'no-op selection');
    controller.chooseAccount('202');
    controller.chooseAccount('101');
    expect(controller.ctraderScope, scopeA + 2);
    holding = false;
    release.complete();
    await rejected;
    expect(controller.recentQuoteFor(symbol), isNull);
    expect(await controller.pointSize(symbol), closeTo(.01, 1e-10));
    expect((await controller.paperQuote(symbol)).bid, 2000.25);
  });

  test('account refresh response arriving after disconnect stays disconnected',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'tradelab_flutter_ctrader_session': 'old-session',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    final api = MarketApi(client: MockClient((request) async {
      expect(request.url.path, '/v1/accounts');
      entered.complete();
      return response.future;
    }));
    final controller = MarketController(api: api);
    addTearDown(controller.dispose);
    final restore = controller.initialize(enableDeepLinks: false);
    await entered.future;
    await controller.disconnect();
    response.complete(_response({'accounts': [
      {'accountId': '101', 'broker': 'Old', 'isLive': true},
    ]}));
    await restore;
    expect(controller.ctraderConnected, isFalse);
    expect(controller.accountId, isNull);
    expect(controller.accounts, isEmpty);
  });

  test('session headers carry the requesting token and ignore error replies',
      () async {
    final rotations = <(String, String)>[];
    var status = 200;
    final api = MarketApi(
      client: MockClient((_) async => http.Response('{"accounts":[]}', status,
          headers: {'x-tradelab-session': 'token-b'})),
      onSessionRefresh: (request, refreshed) =>
          rotations.add((request, refreshed)),
    );
    addTearDown(api.close);
    await api.accounts('token-a');
    expect(rotations, [('token-a', 'token-b')]);
    status = 401;
    await expectLater(api.accounts('token-a'), throwsA(isA<MarketDataException>()));
    expect(rotations, hasLength(1));
  });
}

http.Response _response(Map<String, Object?> body) =>
    http.Response(jsonEncode(body), 200);
