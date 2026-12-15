import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_data_window.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  test('additional native cTrader frames use the exact broker period and grid', () async {
    final day = DateTime.utc(2025, 1, 1).millisecondsSinceEpoch;
    for (final (frame, code, minutes) in [
      ('4m', 'M4', 4), ('10m', 'M10', 10), ('12h', 'H12', 720),
    ]) {
      var misaligned = false;
      final step = minutes * 60000;
      final api = MarketApi(client: MockClient((request) async {
        if (request.url.path == '/v1/symbols') {
          return http.Response(jsonEncode({
            'accountId': '7',
            'symbols': [{'symbolName': 'XAUUSD', 'symbolId': 42}],
          }), 200);
        }
        expect(request.url.queryParameters['period'], code);
        return http.Response(jsonEncode({
          'accountId': '7', 'source': 'ctrader', 'symbolId': '42',
          'period': code, 'hasMore': false,
          'candles': [{
            'timestamp': day + (misaligned ? 60000 : step),
            'open': 2, 'high': 3, 'low': 1, 'close': 2,
          }],
        }), 200);
      }));
      addTearDown(api.close);
      Future<List<MarketBar>> pull() => api.ctraderCandles(
        token: 'offline', accountId: '7', symbol: 'XAUUSD', timeframe: frame,
        before: DateTime.fromMillisecondsSinceEpoch(day + 2 * step, isUtc: true),
      );
      expect((await pull()).single.timestamp, day + step);
      misaligned = true;
      await expectLater(pull(), throwsA(isA<MarketDataException>()));
    }
  });

  test('closed-page transport recovery repeats exact cursor once if still current',
      () async {
    final cutoff = DateTime.utc(2025, 1, 1, 12);
    for (final retired in [false, true]) {
      var current = true;
      final pages = <Uri>[];
      final api = MarketApi(client: MockClient((request) async {
        if (request.url.path == '/v1/symbols') {
          return http.Response(jsonEncode({
            'accountId': '7',
            'symbols': [{'symbolName': 'XAUUSD', 'symbolId': 42}],
          }), 200);
        }
        pages.add(request.url);
        if (pages.length == 1) {
          if (retired) current = false;
          throw http.ClientException('connection dropped');
        }
        return http.Response(jsonEncode({
          'accountId': '7', 'source': 'ctrader', 'symbolId': '42', 'period': 'M5',
          'hasMore': false, 'queryMode': 'count_back',
          'candles': [{
            'timestamp': cutoff.millisecondsSinceEpoch - 600000,
            'open': 2200, 'high': 2204, 'low': 2199, 'close': 2203, 'volume': 13,
          }],
        }), 200);
      }));
      addTearDown(api.close);
      final page = api.ctraderCandles(token: 'fixture', accountId: '7',
          symbol: 'XAUUSD', timeframe: '5m', before: cutoff,
          olderPage: true, maxBars: 128, retryReadIf: () => current);
      if (retired) {
        await expectLater(page, throwsA(isA<MarketDataException>()));
        expect(pages, hasLength(1));
      } else {
        expect(await page, hasLength(1));
        expect(pages, hasLength(2));
        expect(pages.last, pages.first);
      }
    }
  });

  test('captured XAUUSD M3 reference remains exact in a simulated cTrader chart and CSV',
      () async {
    final fixture = jsonDecode(File(
      'test/fixtures/xauusd_fxcm_tradingview_3m_reference.json').readAsStringSync())
        as Map<String, dynamic>;
    final rows = (fixture['referenceBars'] as List).cast<Map<String, dynamic>>();
    final cutoff = DateTime.parse(fixture['cutoffUtc'] as String);
    const fields = ['open', 'high', 'low', 'close'];
    final api = MarketApi(client: MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({
          'accountId': '7',
          'symbols': [{'symbolName': 'XAUUSD', 'symbolId': 42}],
        }), 200);
      }
      expect(request.url.path, '/v1/candles');
      expect(request.url.queryParameters['period'], 'M3');
      expect(request.url.queryParameters['symbolId'], '42');
      expect(request.url.queryParameters['accountId'], '7');
      expect(request.url.queryParameters['to'],
        cutoff.millisecondsSinceEpoch.toString());
      // The fixture is from TradingView, not from a live cTrader account.
      return http.Response(jsonEncode({
        'accountId': '7', 'source': 'ctrader', 'symbolId': '42',
        'period': 'M3', 'hasMore': false,
        'candles': [
          for (final r in rows) {
            'timestamp': DateTime.parse(r['utc'] as String).millisecondsSinceEpoch,
            for (final k in fields) k: double.parse(r[k] as String),
          },
        ],
      }), 200);
    }));
    addTearDown(api.close);
    final candles = await api.ctraderCandles(
      token: 'fixture', accountId: '7', symbol: 'XAUUSD', timeframe: '3m', before: cutoff);
    expect(candles, hasLength(3));
    final window = ChartDataWindow(
      candles: [for (final b in candles) b.candle],
      timestamps: [for (final b in candles) b.timestamp],
      series: const {}, symbol: 'XAUUSD', source: 'fixture', timeframe: '3m',
      replay: false, selected: 0);
    final csv = window.csv(0, 2).trim().split('\n');
    for (var i = 0; i < rows.length; i++) {
      final cells = csv[i + 1].split(',').map((v) => v.replaceAll('"', '')).toList();
      expect(DateTime.parse(cells[5]), DateTime.parse(rows[i]['utc'] as String));
      expect(cells.sublist(6, 10).map((v) => double.parse(v).toStringAsFixed(2)),
        [for (final field in fields) rows[i][field]]);
    }
  });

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
              {'symbolName': 'OIL.CFD', 'symbolId': 89},
              {'symbolName': 'OLD.CFD', 'symbolId': 90, 'archived': true},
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
    final catalog = await api.ctraderSymbolCatalog(token: 'same', accountId: '7');
    expect(catalog, {'EURUSD': 50, 'OIL.CFD': 89});
    expect(() => catalog['OTHER'] = 99, throwsUnsupportedError);
    expect(await resolve('oil.cfd'), 89);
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
