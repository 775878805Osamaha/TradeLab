import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  test('history resolves broker IDs again when cTrader session changes',
      () async {
    final requests = <String>[];
    final now = DateTime.utc(2025, 1, 1, 12);
    final api = MarketApi(client: MockClient((request) async {
      final id = request.headers['authorization'] == 'Bearer old' ? 42 : 84;
      if (request.url.path == '/v1/symbols') {
        requests.add('symbols:$id');
        return http.Response(
            jsonEncode({
              'accountId': '7',
              'symbols': [
                {'symbolName': 'XAU/USD', 'symbolId': id},
              ]
            }),
            200);
      }
      expect(request.url.path, '/v1/candles');
      expect(request.url.queryParameters['symbolId'], '$id');
      requests.add('candles:$id');
      return http.Response(
          jsonEncode({
            'accountId': '7',
            'symbolId': '$id',
            'source': 'ctrader',
            'period': 'M1',
            'hasMore': false,
            'candles': [
              {
                'timestamp': now.millisecondsSinceEpoch - 60000,
                'open': id,
                'high': id,
                'low': id,
                'close': id
              },
            ],
          }),
          200);
    }));
    addTearDown(api.close);
    Future<double> close(String token) async => (await api.ctraderCandles(
          token: token,
          accountId: '7',
          symbol: 'XAU/USD',
          timeframe: '1m',
          before: now,
        ))
            .single
            .candle
            .close;
    expect(await close('old'), 42);
    expect(await close('old'), 42);
    expect(await close('new'), 84);
    expect(requests,
        ['symbols:42', 'candles:42', 'candles:42', 'symbols:84', 'candles:84']);
  });

  test('rejects wrong account and ambiguous broker symbol IDs', () async {
    var echo = '8';
    final api = MarketApi(client: MockClient((r) async {
      expect(r.url.path, '/v1/symbols');
      return http.Response(
          jsonEncode({
            'accountId': echo,
            'symbols': [
              {'symbolName': 'XAUUSD', 'symbolId': 42},
              {'symbolName': 'XAU/USD', 'symbolId': 43},
              {'symbolName': 'XAUUSD', 'symbolId': 42},
              {'symbolName': 'EURUSD', 'symbolId': 50},
              {'symbolName': 'EUR/USD', 'symbolId': 50},
            ]
          }),
          200);
    }));
    addTearDown(api.close);
    Future<int> resolve(String symbol) =>
        api.symbolId(token: 'same', accountId: '7', symbol: symbol);
    await expectLater(resolve('EURUSD'), throwsA(isA<MarketDataException>()));
    echo = '7';
    expect(await resolve('eur/usd'), 50);
    await expectLater(resolve('XAUUSD'), throwsA(isA<MarketDataException>()));
  });

  test('rejects fractional epochs and mistyped prices without coercing', () {
    const valid = {
      'timestamp': 120000,
      'open': 100,
      'high': 101,
      'low': 98,
      'close': 100
    };
    List<MarketBar> parse(Map row) => parseVerifiedBars([row],
        sourceType: TradeSource.ctrader, minTime: 100000, maxTime: 180000);
    expect(parse(valid).single.timestamp, 120000);
    for (final malformed in [
      <String, Object>{'timestamp': 120000.5},
      <String, Object>{'timestamp': '120000'},
      <String, Object>{'high': '101'}
    ]) {
      expect(() => parse({...valid, ...malformed}),
          throwsA(isA<MarketDataException>()));
    }
  });
  test(
      'BID ticks and display precision reject stale account or malformed fields',
      () async {
    const start = 1735732800000;
    var tickAccount = '9';
    dynamic tickTime = start;
    dynamic price = 2330.17;
    var detailSymbol = '99';
    dynamic digits = 2;
    final api = MarketApi(client: MockClient((request) async {
      return http.Response(
          jsonEncode(switch (request.url.path) {
            '/v1/symbols' => {
                'accountId': '7',
                'symbols': [
                  {'symbolName': 'XAUUSD', 'symbolId': 42},
                ]
              },
            '/v1/ticks' => {
                'accountId': tickAccount,
                'symbolId': '42',
                'source': 'ctrader',
                'quoteType': 'bid',
                'hasMore': false,
                'ticks': [
                  {'timestamp': tickTime, 'price': price}
                ],
              },
            '/v1/symbol-detail' => {
                'accountId': '7',
                'symbolId': detailSymbol,
                'source': 'ctrader',
                'digits': digits,
              },
            _ => throw StateError('Unexpected endpoint'),
          }),
          200);
    }));
    addTearDown(api.close);
    final failed = throwsA(isA<MarketDataException>());
    Future<List<MarketTick>> ticks() => api.ctraderBidTicksRange(
        token: 'mock',
        accountId: '7',
        symbol: 'XAUUSD',
        fromMs: start,
        toMs: start + 1);
    Future<double> point() =>
        api.ctraderPointSize(token: 'mock', accountId: '7', symbol: 'XAUUSD');
    await expectLater(ticks(), failed);
    tickAccount = '7';
    tickTime = start + .5;
    await expectLater(ticks(), failed);
    tickTime = start;
    price = '2330.17';
    await expectLater(ticks(), failed);
    price = 2330.17;
    expect((await ticks()).single.bid, price);
    await expectLater(point(), failed);
    detailSymbol = '42';
    digits = 2.5;
    await expectLater(point(), failed);
    digits = 2;
    expect(await point(), .01);
  });
}
