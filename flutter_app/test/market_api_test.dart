import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_data_window.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/replay/replay_intrabar_window.dart';

void main() {
  test('Flutter login is blocked until compatible gateway version is deployed', () async {
    final old = MarketApi(client: MockClient((_) async =>
      http.Response(jsonEncode({'status':'ok','authEnabled':true}),200)));
    expect(await old.supportsFlutterOAuth(), isFalse);
    final updated = MarketApi(client: MockClient((_) async =>
      http.Response(jsonEncode({'status':'ok','authEnabled':true,
        'flutterOAuthSupported':true}),200)));
    expect(await updated.supportsFlutterOAuth(), isTrue);
  });

  test('Binance candles use public Binance endpoint and reject open candles', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode([
        [1000, '100', '102', '99', '101', '7', 1999],
        [2000, '101', '104', '100', '103', '3', 2999],
      ]), 200);
    });
    final api = MarketApi(client: client);
    final bars = await api.binanceCandles(symbol: 'BTCUSDT', timeframe: '15m',
      before: DateTime.fromMillisecondsSinceEpoch(2200, isUtc: true));
    expect(bars.length, 1);
    expect(bars.single.candle.close, 101);
  });

  test('Binance rejects fractional, reversed and repeated provider timestamps', () async {
    List<Object> row(num open, num close) =>
        [open, '100', '102', '99', '101', '7', close];
    final invalid = [
      [row(1000.25, 59999)],
      [row(1000, 59999.25)],
      [row(1000, 999)],
      [row(1000, 59999), row(1000, 59999)],
    ];
    for (final rows in invalid) {
      final api = MarketApi(client: MockClient((_) async =>
        http.Response(jsonEncode(rows), 200)));
      await expectLater(api.binanceCandles(symbol: 'BTCUSDT', timeframe: '1m'),
        throwsA(isA<MarketDataException>()));
    }
  });

  test('a future Binance cutoff cannot mark a forming candle as closed', () async {
    final future = DateTime.now().toUtc().add(const Duration(minutes: 15));
    final start = future.millisecondsSinceEpoch;
    final api = MarketApi(client: MockClient((_) async => http.Response(
      jsonEncode([[start, '100', '102', '99', '101', '7', start + 59999]]), 200)));
    expect(await api.binanceCandles(symbol: 'BTCUSDT', timeframe: '1m',
      before: future.add(const Duration(hours: 1))), isEmpty);
  });

  test('Binance requires exact calendar open and close boundaries', () async {
    final february = DateTime.utc(2024, 2).millisecondsSinceEpoch;
    final march = DateTime.utc(2024, 3).millisecondsSinceEpoch;
    final monday = DateTime.utc(2024, 2, 5).millisecondsSinceEpoch;
    final nextMonday = DateTime.utc(2024, 2, 12).millisecondsSinceEpoch;
    for (final (frame, start, end) in [
      ('1M', february, march),
      ('1W', monday, nextMonday),
    ]) {
      Future<List<MarketBar>> load(int open, int close) =>
        MarketApi(client: MockClient((_) async => http.Response(
          jsonEncode([[open, '100', '102', '99', '101', '7', close]]), 200)))
          .binanceCandles(symbol: 'BTCUSDT', timeframe: frame);
      expect(await load(start, end - 1), hasLength(1));
      await expectLater(load(start, end - 2), throwsA(isA<MarketDataException>()));
      await expectLater(load(start + 1, end - 1), throwsA(isA<MarketDataException>()));
    }
  });

  for (final capture in ['daily', 'minute']) {
    test('observed TradingView BTCUSDT $capture candles match TradeLab OHLC and UTC exports', () async {
      final fixture = jsonDecode(File('test/fixtures/tradingview_binance_${capture}_parity.json')
          .readAsStringSync()) as Map<String, dynamic>;
      final captured = (fixture['tradingViewRows'] as List).cast<Map<String, dynamic>>();
      final symbol = fixture['symbol'] as String;
      final frame = fixture['interval'] as String;
      final cutoff = DateTime.parse(fixture['cutoffUtc'] as String);
      final source = MarketApi(client: MockClient((request) async {
        expect(request.url.host, 'api.binance.com');
        expect(request.url.path, '/api/v3/klines');
        expect(request.url.queryParameters, {
          'symbol': symbol, 'interval': frame == '1D' ? '1d' : '1m', 'limit': '3',
          'endTime': (cutoff.millisecondsSinceEpoch - 1).toString(),
        });
        return http.Response(jsonEncode(fixture['binanceRows']), 200);
      }));
      final bars = await source.binanceCandles(
        symbol: symbol, timeframe: frame, limit: 3, before: cutoff);
      expect(bars, hasLength(captured.length));
      final window = ChartDataWindow(
        candles: [for (final bar in bars) bar.candle],
        timestamps: [for (final bar in bars) bar.timestamp],
        series: const {}, symbol: symbol, source: 'binance', timeframe: frame,
        replay: false, selected: 0,
      );
      final csvRows = window.csv(0, bars.length - 1).trim().split('\n');
      expect(csvRows, hasLength(captured.length + 1));
      const fields = ['Open', 'High', 'Low', 'Close'];
      for (var i = 0; i < captured.length; i++) {
        final row = captured[i];
        final expectedUtc = DateTime.parse(row['utc'] as String);
        final expected = (row['ohlc'] as List).cast<String>();
        expect(bars[i].timestamp, expectedUtc.millisecondsSinceEpoch);
        final data = window.valuesAt(i);
        expect([for (final field in fields) data[field]!.toStringAsFixed(2)], expected);
        final csv = csvRows[i + 1].split(',').map((cell) => cell.replaceAll('"', '')).toList();
        expect(DateTime.parse(csv[5]), expectedUtc);
        expect(csv.sublist(6, 10).map((v) => double.parse(v).toStringAsFixed(2)), expected);
        final marketVolume = double.parse((fixture['binanceRows'] as List)[i][5] as String);
        expect(window.volumeAt(i), marketVolume);
        expect(double.parse(csv.last), marketVolume);
      }
    });
  }

  test('forbids unapproved Binance symbols', () async {
    final api = MarketApi(client: MockClient((_) async => http.Response('[]', 200)));
    expect(() => api.binanceCandles(symbol: 'XAUUSD', timeframe: '15m'),
        throwsA(isA<MarketDataException>()));
  });

  test('rejects corrupted OHLC and backward broker timestamps', () {
    expect(() => parseVerifiedBars([
      {'timestamp': 1500, 'open': 100, 'high': 101, 'low': 98, 'close': 100},
      {'timestamp': 1400, 'open': 100, 'high': 101, 'low': 98, 'close': 100},
    ], sourceType: TradeSource.ctrader, minTime: 1000, maxTime: 2000),
        throwsA(isA<MarketDataException>()));
    expect(() => validateBars([const MarketBar(1, TradeCandle(101, 102, 100, 103))]),
        throwsA(isA<MarketDataException>()));
  });

  test('cTrader M1 requests bounded recent closed candles only', () async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final lastClosedMinute =
        (now ~/ 60000) * 60000 - 60000;
    final seen = <Uri>[];
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42}
        ]}), 200);
      }
      seen.add(request.url);
      expect(request.url.path, '/v1/candles');
      expect(request.url.queryParameters['period'], 'M1');
      expect(request.url.queryParameters['symbolId'], '42');
      expect(request.url.queryParameters['count'], '900');
      final from = int.parse(request.url.queryParameters['from']!);
      final to = int.parse(request.url.queryParameters['to']!);
      expect(to - from, 900 * 60000);
      expect(to % 60000, 59999);
      expect(to, lessThan(now));
      return http.Response(jsonEncode({
        'source': 'ctrader', 'period': 'M1', 'symbolId': '42',
        'accountId': '7',
        'hasMore': false,
        'candles': [
          {'timestamp': lastClosedMinute, 'open': 4110.0,
           'high': 4111.0, 'low': 4109.0, 'close': 4110.5},
        ],
      }), 200);
    });
    final api = MarketApi(client: client);
    final candles = await api.ctraderCandles(
      token: 'test', accountId: '7', symbol: 'XAUUSD',
      timeframe: '1m', before: DateTime.now().toUtc(),
    );
    expect(candles, hasLength(1));
    expect(candles.single.timestamp, lastClosedMinute);
    expect(seen, hasLength(1));
  });

  test('cTrader never requests still-forming daily, weekly or monthly bars',
      () async {
    final now = DateTime.now().toUtc();
    final cutoffByPeriod = {
      'D1': DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch - 1,
      'W1': DateTime.utc(now.year, now.month, now.day)
          .subtract(Duration(days: now.weekday - DateTime.monday))
          .millisecondsSinceEpoch - 1,
      'MN1': DateTime.utc(now.year, now.month).millisecondsSinceEpoch - 1,
    };
    final requested = <String, int>{};
    final api = MarketApi(client: MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      expect(request.url.path, '/v1/candles');
      final period = request.url.queryParameters['period']!;
      final to = int.parse(request.url.queryParameters['to']!);
      expect(to, lessThanOrEqualTo(cutoffByPeriod[period]!));
      requested[period] = to;
      return http.Response(jsonEncode({
        'source': 'ctrader', 'period': period, 'symbolId': '42',
        'accountId': '7', 'hasMore': false, 'candles': [],
      }), 200);
    }));
    for (final timeframe in ['1D', '1W', '1M']) {
      final bars = await api.ctraderCandles(
        token: 'test', accountId: '7', symbol: 'XAUUSD',
        timeframe: timeframe, before: now.add(const Duration(days: 40)),
      );
      expect(bars, isEmpty);
    }
    expect(requested.keys.toSet(), {'D1', 'W1', 'MN1'});
  });

  test('cTrader reports unusable provider OHLC distinctly from bad requests',
      () async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42}
        ]}), 200);
      }
      return http.Response(
        jsonEncode({'error': 'ctrader_candle_history_unusable'}), 502,
      );
    });
    final api = MarketApi(client: client);
    await expectLater(
      api.ctraderCandles(token: 'test', accountId: '7',
        symbol: 'XAUUSD', timeframe: '1m',
        before: DateTime.now().toUtc()),
      throwsA(isA<MarketDataException>().having(
        (error) => error.message, 'message',
        contains('شموع غير متسقة'))),
    );
  });

  test('cTrader M1 rejects another authorized broker account', () async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final closed = (now ~/ 60000) * 60000 - 60000;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42}
        ]}), 200);
      }
      return http.Response(jsonEncode({
        'source': 'ctrader', 'period': 'M1', 'symbolId': '42',
        // A legitimate feed from a different account must be rejected.
        'accountId': '8', 'hasMore': false,
        'candles': [
          {'timestamp': closed, 'open': 4110.0,
           'high': 4111.0, 'low': 4109.0, 'close': 4110.5},
        ],
      }), 200);
    });
    final api = MarketApi(client: client);
    await expectLater(api.ctraderCandles(
      token: 'test', accountId: '7', symbol: 'XAUUSD',
      timeframe: '1m', before: DateTime.now().toUtc(),
    ), throwsA(isA<MarketDataException>()));
  });

  test('verified truncated cTrader page is shown and older pages use an exclusive cursor',
      () async {
    const step = 15 * 60000;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final latestClosed = (now ~/ step) * step - step;
    final earlier = latestClosed - step;
    final requests = <Uri>[];
    Map<String, Object> bar(int timestamp) => {
      'timestamp': timestamp, 'open': 4110.0,
      'high': 4111.0, 'low': 4109.0, 'close': 4110.5,
    };
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      expect(request.url.path, '/v1/candles');
      expect(request.url.queryParameters['period'], 'M15');
      requests.add(request.url);
      return http.Response(jsonEncode({
        'source': 'ctrader', 'period': 'M15',
        'symbolId': '42', 'accountId': '7',
        'hasMore': requests.length == 1,
        'candles': requests.length == 1
            ? [bar(earlier), bar(latestClosed)]
            : [bar(earlier - step)],
      }), 200);
    });
    final api = MarketApi(client: client);
    final visible = await api.ctraderCandles(
      token: 'test', accountId: '7', symbol: 'XAUUSD',
      timeframe: '15m', before: DateTime.now().toUtc(),
    );
    expect(visible.map((bar) => bar.timestamp).toList(),
        [earlier, latestClosed]);

    final older = await api.ctraderCandles(
      token: 'test', accountId: '7', symbol: 'XAUUSD',
      timeframe: '15m',
      before: DateTime.fromMillisecondsSinceEpoch(earlier - 1, isUtc: true),
    );
    expect(older.map((bar) => bar.timestamp).toList(), [earlier - step]);
    expect(int.parse(requests.last.queryParameters['to']!), earlier - 1);
    expect(requests, hasLength(2));
  });

  test('cTrader rejects truncated pages without a valid history cursor',
      () async {
    for (final mode in ['empty', 'malformed']) {
      final client = MockClient((request) async {
        if (request.url.path == '/v1/symbols') {
          return http.Response(jsonEncode({'symbols': [
            {'symbolName': 'XAUUSD', 'symbolId': 42},
          ]}), 200);
        }
        return http.Response(jsonEncode({
          'source': 'ctrader', 'period': 'M15',
          'symbolId': '42', 'accountId': '7',
          'hasMore': mode == 'empty' ? true : 'true',
          'candles': [],
        }), 200);
      });
      final api = MarketApi(client: client);
      await expectLater(api.ctraderCandles(
        token: 'test', accountId: '7', symbol: 'XAUUSD',
        timeframe: '15m', before: DateTime.now().toUtc(),
      ), throwsA(isA<MarketDataException>()));
    }
  });

  test('cTrader M1 refuses incomplete pages or active-minute candles',
      () async {
    for (final mode in ['truncated', 'forming']) {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      final activeMinute = (now ~/ 60000) * 60000;
      final client = MockClient((request) async {
        if (request.url.path == '/v1/symbols') {
          return http.Response(jsonEncode({'symbols': [
            {'symbolName': 'XAUUSD', 'symbolId': 42}
          ]}), 200);
        }
        return http.Response(jsonEncode({
          'source': 'ctrader', 'period': 'M1', 'symbolId': '42',
        'accountId': '7',
          'hasMore': mode == 'truncated',
          'candles': [
            {'timestamp': activeMinute, 'open': 4110.0,
             'high': 4110.5, 'low': 4109.5, 'close': 4110.2}
          ],
        }), 200);
      });
      final api = MarketApi(client: client);
      await expectLater(
        api.ctraderCandles(token:'test', accountId:'7',
          symbol:'XAUUSD', timeframe:'1m',
          before:DateTime.now().toUtc()),
        throwsA(isA<MarketDataException>()),
      );
    }
  });

  test('cTrader rejects unverified source even for correctly shaped bars', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42, 'archived': false},
        ]}), 200);
      }
      return http.Response(jsonEncode({'source':'fabricated', 'period':'M15',
        'symbolId':'42', 'candles': []}), 200);
    });
    final api = MarketApi(client: client);
    expect(() => api.ctraderCandles(token:'secret', accountId:'1',
        symbol:'XAUUSD', timeframe:'15m', before:DateTime.utc(2026, 11, 8)),
        throwsA(isA<MarketDataException>()));
  });

  test('cTrader does not build range candles from incomplete tick pages', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      return http.Response(jsonEncode({'source':'ctrader', 'quoteType':'bid',
        'symbolId':'42', 'hasMore':true, 'ticks': []}), 200);
    });
    final api = MarketApi(client: client);
    expect(() => api.ctraderBidTicks(token:'secret', accountId:'1',
        symbol:'XAUUSD', before:DateTime.utc(2026, 11, 8)),
        throwsA(isA<MarketDataException>()));
  });

  test('cTrader tick errors explain broker rejection and failed transport',
      () async {
    for (final item in const [
      ('ctrader_tick_history_unusable', 'غير مكتملة'),
      ('ctrader_broker_rejected_request', 'رفض وسيط'),
      ('ctrader_response_timeout', 'مهلة'),
      ('ctrader_connection_failed', 'اتصال'),
    ]) {
      final api = MarketApi(client: MockClient((request) async {
        if (request.url.path == '/v1/symbols') {
          return http.Response(jsonEncode({'symbols': [
            {'symbolName': 'XAUUSD', 'symbolId': 42}
          ]}), 200);
        }
        expect(request.url.path, '/v1/ticks');
        return http.Response(jsonEncode({'error': item.$1}), 503);
      }));
      await expectLater(
        api.ctraderBidTicksRange(
          token: 'fake', accountId: '1', symbol: 'XAUUSD',
          fromMs: 1700000000000, toMs: 1700003600000,
        ),
        throwsA(isA<MarketDataException>().having(
          (error) => error.message, 'message', contains(item.$2))),
      );
    }
  });

  test('cTrader fills truncated tick pages by splitting exact milliseconds',
      () async {
    final end = DateTime.utc(2026, 11, 8).millisecondsSinceEpoch;
    final start = end - const Duration(days: 6).inMilliseconds;
    final middle = start + (end - start) ~/ 2;
    final intervals = <(int, int)>[];
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      expect(request.url.path, '/v1/ticks');
      final from = int.parse(request.url.queryParameters['from']!);
      final to = int.parse(request.url.queryParameters['to']!);
      intervals.add((from, to));
      if (from == start && to == end) {
        return http.Response(jsonEncode({
          'source': 'ctrader', 'quoteType': 'bid',
          'symbolId': '42', 'hasMore': true, 'ticks': [],
        }), 200);
      }
      final rows = from == start && to == middle
          ? [
              {'timestamp': middle, 'price': 1900.1},
              {'timestamp': middle, 'price': 1900.2},
            ]
          : [
              {'timestamp': middle + 1, 'price': 1900.3},
              {'timestamp': middle + 1, 'price': 1900.4},
            ];
      return http.Response(jsonEncode({
        'source': 'ctrader', 'quoteType': 'bid',
        'symbolId': '42', 'hasMore': false, 'ticks': rows,
      }), 200);
    });
    final api = MarketApi(client: client);
    final ticks = await api.ctraderBidTicks(
      token: 'secret', accountId: '1', symbol: 'XAUUSD',
      before: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
    );
    expect(intervals, [
      (start, end),
      (start, middle),
      (middle + 1, end),
    ]);
    expect(ticks.map((tick) => tick.timestamp).toList(),
        [middle, middle, middle + 1, middle + 1]);
    expect(ticks.map((tick) => tick.bid).toList(),
        [1900.1, 1900.2, 1900.3, 1900.4]);
  });

  test('incremental BID refresh requests exactly the missing milliseconds',
      () async {
    final toMs = DateTime.utc(2026, 11, 8).millisecondsSinceEpoch;
    final fromMs = toMs - const Duration(minutes: 5).inMilliseconds;
    var brokerCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      brokerCalls++;
      expect(request.url.path, '/v1/ticks');
      expect(request.url.queryParameters['from'], '$fromMs');
      expect(request.url.queryParameters['to'], '$toMs');
      return http.Response(jsonEncode({
        'source': 'ctrader', 'quoteType': 'bid',
        'symbolId': '42', 'hasMore': false, 'ticks': [
          {'timestamp': fromMs, 'price': 2000.0},
          {'timestamp': fromMs, 'price': 2000.1},
          {'timestamp': toMs, 'price': 2000.2},
        ],
      }), 200);
    });
    final api = MarketApi(client: client);
    final ticks = await api.ctraderBidTicksRange(
      token: 'secret', accountId: '1', symbol: 'XAUUSD',
      fromMs: fromMs, toMs: toMs);
    expect(brokerCalls, 1);
    expect(ticks.map((tick) => tick.bid).toList(),
        [2000.0, 2000.1, 2000.2]);
  });

  test('incremental BID requests reject invalid or oversized windows', () async {
    final api = MarketApi(client: MockClient((_) async =>
        fail('Invalid BID window should never reach a provider')));
    await expectLater(
      api.ctraderBidTicksRange(token: 'secret', accountId: '1',
        symbol: 'XAUUSD', fromMs: 300, toMs: 299),
      throwsA(isA<MarketDataException>()),
    );
    await expectLater(
      api.ctraderBidTicksRange(token: 'secret', accountId: '1',
        symbol: 'XAUUSD', fromMs: 1,
        toMs: 1 + const Duration(days: 7).inMilliseconds),
      throwsA(isA<MarketDataException>()),
    );
  });

  test('cTrader symbol metadata is reused for repeated market requests and reset safely', () async {
    var symbolRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        symbolRequests++;
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
        ]}), 200);
      }
      expect(request.url.path, '/v1/spot');
      expect(request.url.queryParameters['symbolId'], '42');
      return http.Response(jsonEncode({
        'source': 'ctrader', 'symbolId': '42', 'timestamp': 1700000000000,
        'bid': 2000, 'ask': 2000.2,
      }), 200);
    });
    final api = MarketApi(client: client);
    expect(await api.ctraderBid(token: 'token', accountId: '1', symbol: 'XAUUSD'), 2000);
    expect(await api.ctraderBid(token: 'token', accountId: '1', symbol: 'XAUUSD'), 2000);
    expect(symbolRequests, 1);
    api.forgetCTraderSymbols();
    expect(await api.ctraderBid(token: 'token', accountId: '1', symbol: 'XAUUSD'), 2000);
    expect(symbolRequests, 2);
  });

  test('parallel forex quotes share one authorized broker symbol-list request', () async {
    var symbolRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/symbols') {
        symbolRequests++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return http.Response(jsonEncode({'symbols': [
          {'symbolName': 'XAUUSD', 'symbolId': 42},
          {'symbolName': 'EURUSD', 'symbolId': 43},
        ]}), 200);
      }
      final id = request.url.queryParameters['symbolId'];
      return http.Response(jsonEncode({
        'source': 'ctrader', 'symbolId': id, 'timestamp': 1700000000000,
        'bid': 1.25, 'ask': 1.26,
      }), 200);
    });
    final api = MarketApi(client: client);
    final quotes = await Future.wait([
      api.ctraderBid(token: 'token', accountId: '1', symbol: 'XAUUSD'),
      api.ctraderBid(token: 'token', accountId: '1', symbol: 'EURUSD'),
    ]);
    expect(quotes, [1.25, 1.25]);
    expect(symbolRequests, 1);
  });

  test('Binance paper quote uses verified bid/ask, never last-trade ticker', () async {
    final api = MarketApi(client: MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/ticker/bookTicker');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode({
        'symbol': 'BTCUSDT', 'bidPrice': '105.5', 'askPrice': '106.2',
      }), 200);
    }));
    final quoted = await api.binanceQuote('BTCUSDT');
    expect(quoted.bid, 105.5);
    expect(quoted.ask, 106.2);
    expect(quoted.executionPrice(buy: true), 106.2);
    expect(quoted.executionPrice(buy: false), 105.5);
    quoted.assertFresh(nowMs: DateTime.now().toUtc().millisecondsSinceEpoch);
  });

  test('Binance paper quote rejects crossed and tampered prices', () async {
    final api = MarketApi(client: MockClient((_) async =>
      http.Response(jsonEncode({
        'symbol': 'BTCUSDT', 'bidPrice': '120', 'askPrice': '110',
      }), 200)));
    await expectLater(api.binanceQuote('BTCUSDT'),
      throwsA(isA<MarketDataException>()));
  });
  test('Replay minute window verifies exact provider periods and causal price prefixes', () async {
    const symbol = TradeSymbol('BTCUSDT', 'BTC', InstrumentKind.crypto, TradeSource.binance);
    final start = DateTime.utc(2026,1,1).millisecondsSinceEpoch;
    final parent = MarketBar(start, const TradeCandle(100,119,88,110));
    final before = DateTime.fromMillisecondsSinceEpoch(start + 180000, isUtc: true);
    final valid = [
      [start,'100','101','99','100','1',start + 59999],
      [start+60000,'100','112','98','109','1',start + 119999],
      [start+120000,'109','119','88','110','1',start + 179999],
    ];
    Future<ReplayIntrabarWindow> load(List rows, {TradeSymbol feed = symbol}) {
      final api = MarketApi(client: MockClient((request) async {
        expect(request.url.host, 'api.binance.com');
        expect(request.url.path, '/api/v3/klines');
        expect(request.url.queryParameters, {
          'symbol':'BTCUSDT','interval':'1m','limit':'3','endTime':'${start+179999}',
        });
        return http.Response(jsonEncode(rows),200);
      }));
      return ReplayIntrabarWindow.loadBinance(api:api,symbol:feed,timeframe:'3m',
        parent:parent,now:before);
    }
    final window = await load(valid);
    expect(window.steps,3);
    expect(window.revealed(0),isNull);
    expect(window.revealed(1)!.high,101);
    expect(window.revealed(1)!.low,99);
    expect(window.revealed(2)!.close,109);
    expect(window.revealed(2)!.high,112);
    expect(window.revealed(3)!.low,88);
    expect(window.revealed(3)!.close,110);
    expect(window.revealed(4),isNull);
    await expectLater(load([valid.first,valid.last]), throwsA(isA<MarketDataException>()));
    final incompleteMinute = [valid.first,[...valid[1].take(6), start + 118999],valid.last];
    await expectLater(load(incompleteMinute), throwsA(isA<MarketDataException>()));
    final changedHigh = [...valid.last];
    changedHigh[2] = '118';
    await expectLater(load([valid.first, valid[1], changedHigh]), throwsA(isA<MarketDataException>()));
    await expectLater(load(valid,feed:tradeSymbols.first), throwsA(isA<MarketDataException>()));
  });

  test('Replay update options require a smaller exact Binance divisor', () async {
    const btc = TradeSymbol('BTCUSDT', 'BTC', InstrumentKind.crypto, TradeSource.binance);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '1m'), isEmpty);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '5m'), ['1m']);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '15m'), ['1m', '3m', '5m']);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '4h'),
      ['1m', '3m', '5m', '15m', '30m', '1h']);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '1D'),
      ['1m', '3m', '5m', '15m', '30m', '1h', '4h']);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '1W'), ['1D']);
    expect(ReplayIntrabarWindow.intervalsFor(btc, '1M'), ['1D']);
    expect(ReplayIntrabarWindow.intervalsFor(tradeSymbols.first, '1W'), isEmpty);
    expect(ReplayIntrabarWindow.intervalsFor(tradeSymbols.first, '15m'), isEmpty);
    final start = DateTime.utc(2025, 1, 1).millisecondsSinceEpoch;
    const step = 300000, span = 900000;
    final parent = MarketBar(start, const TradeCandle(100, 120, 90, 110));
    var requests = 0;
    final api = MarketApi(client: MockClient((request) async {
      requests++;
      expect(request.url.queryParameters, {
        'symbol': 'BTCUSDT', 'interval': '5m', 'limit': '3', 'endTime': '${start+span-1}',
      });
      return http.Response(jsonEncode([
        [start,'100','105','98','104','1',start+step-1],
        [start+step,'104','108','95','106','1',start+2*step-1],
        [start+2*step,'106','120','90','110','1',start+span-1],
      ]), 200);
    }));
    Future<ReplayIntrabarWindow> read(String update, String chartFrame) =>
      ReplayIntrabarWindow.loadBinance(api: api, symbol: btc, timeframe: chartFrame,
        parent: parent, interval: update, now: DateTime.utc(2025, 1, 2));
    await expectLater(read('3m', '5m'), throwsA(isA<MarketDataException>()));
    await expectLater(read('15m', '15m'), throwsA(isA<MarketDataException>()));
    expect(requests, 0);
    final actual = await read('5m', '15m');
    expect(actual.interval, '5m');
    expect(actual.steps, 3);
    expect(actual.revealed(0), isNull);
    expect(actual.revealed(1)!.high, 105);
    expect(actual.revealed(2)!.low, 95);
    expect(actual.revealed(3)!.high, 120);
    expect(actual.revealed(3)!.close, 110);
    expect(requests, 1);
  });

  test('daily Replay verifies both 1m pages without exposing the day ahead', () async {
    const btc = TradeSymbol('BTCUSDT', 'BTC', InstrumentKind.crypto, TradeSource.binance);
    final start = DateTime.utc(2025, 1, 1).millisecondsSinceEpoch;
    const stepMs = 60000, count = 1440;
    final parent = MarketBar(start, const TradeCandle(100, 120, 90, 110));
    final queryLog = <(int, int)>[];
    bool endsWithGap = false;
    bool incompleteFirstPage = false;
    final api = MarketApi(client: MockClient((request) async {
      final q = request.url.queryParameters;
      expect(q['symbol'], 'BTCUSDT');
      expect(q['interval'], '1m');
      final limit = int.parse(q['limit']!);
      final endTime = int.parse(q['endTime']!);
      queryLog.add((limit, endTime));
      final first = (endTime + 1 - start) ~/ stepMs - limit;
      List<Object> bar(int i) {
        final ts = start + (endsWithGap && i == 1000 ? i - 1 : i) * stepMs;
        return [
          ts, '100', i == 1439 ? '120' : '106', i == 1439 ? '90' : '98',
          i == 1439 ? '110' : '104', '1', ts + stepMs - 1,
        ];
      }
      final skip = (incompleteFirstPage && first == 0) ? 1 : 0;
      return http.Response(jsonEncode([
        for (var i = first+skip; i<first+limit; i++) bar(i),
      ]), 200);
    }));
    Future<ReplayIntrabarWindow> read({int? previous}) =>
      ReplayIntrabarWindow.loadBinance(api: api, symbol: btc, timeframe: '1D',
        parent: parent, previousChartTimestamp: previous, now: DateTime.utc(2025,1,2));
    final window = await read(previous: start-count*stepMs);
    expect(queryLog, [
      (1000, start+1000*stepMs-1), (440, start+count*stepMs-1),
    ]);
    expect(window.steps, 1440);
    expect(window.revealed(1000)!.high, 106);
    expect(window.revealed(1001)!.high, 106);
    expect(window.revealed(1439)!.low, 98);
    expect(window.revealed(1440)!.high, 120);
    expect(window.revealed(1440)!.close, 110);
    expect(window.revealed(1441), isNull);

    queryLog.clear();
    await expectLater(read(previous: start-2*count*stepMs),
      throwsA(isA<MarketDataException>()));
    expect(queryLog, isEmpty, reason: 'Do not fetch after a missing chart candle');
    endsWithGap = true;
    await expectLater(read(), throwsA(isA<MarketDataException>()));
    expect(queryLog, hasLength(2));
    queryLog.clear();
    endsWithGap = false;
    incompleteFirstPage = true;
    await expectLater(read(), throwsA(isA<MarketDataException>()));
    expect(queryLog, hasLength(1));
  });

  test('calendar Replay verifies Binance weekly and monthly history, day by day', () async {
    final cases = jsonDecode(File('test/fixtures/binance_calendar_replay.json')
        .readAsStringSync()) as List;
    for (final data in cases) {
      final symbolCode = data['symbol'] as String;
      final symbol = TradeSymbol(symbolCode, symbolCode, InstrumentKind.crypto, TradeSource.binance);
      final frame = data['frame'] == '1w' ? '1W' : '1M';
      final raw = data['parent'] as List;
      final start = raw[0] as int;
      final end = (raw[6] as int) + 1;
      final date = DateTime.fromMillisecondsSinceEpoch(start, isUtc: true);
      final previous = (frame == '1W' ? date.subtract(const Duration(days: 7))
          : DateTime.utc(date.year, date.month - 1)).millisecondsSinceEpoch;
      const dayMs = Duration.millisecondsPerDay;
      double price(List row, int index) => double.parse(row[index] as String);
      final parent = MarketBar(start, TradeCandle(
        price(raw, 1), price(raw, 2), price(raw, 3), price(raw, 4)));
      final days = data['daily'] as List;
      final requests = <Uri>[];
      List rows = days;
      final api = MarketApi(client: MockClient((r) async {
        requests.add(r.url);
        return http.Response(jsonEncode(rows), 200);
      }));
      Future<ReplayIntrabarWindow> load({
        int? last, int? nowMs, int? offset, String interval = '1D',
      }) => ReplayIntrabarWindow.loadBinance(api: api, symbol: symbol,
        timeframe: frame, parent: MarketBar(start + (offset ?? 0), parent.candle),
        interval: interval, previousChartTimestamp: last ?? previous,
        now: DateTime.fromMillisecondsSinceEpoch(nowMs ?? end, isUtc: true));

      await expectLater(load(nowMs: end - 1), throwsA(isA<MarketDataException>()));
      await expectLater(load(offset: dayMs), throwsA(isA<MarketDataException>()));
      await expectLater(load(last: previous - dayMs), throwsA(isA<MarketDataException>()));
      await expectLater(load(interval: '4h'), throwsA(isA<MarketDataException>()));
      expect(requests, isEmpty, reason: 'Reject unclosed, unaligned or unsupported windows before I/O');

      final window = await load();
      expect(window.steps, (end - start) ~/ dayMs);
      expect(requests.single.queryParameters, {
        'symbol': symbolCode, 'interval': '1d', 'limit': '${days.length}', 'endTime': '${end - 1}',
      });
      expect(window.revealed(0), isNull);
      var high = double.negativeInfinity, low = double.infinity;
      for (var i = 0; i < days.length; i++) {
        high = math.max(high, price(days[i] as List, 2));
        low = math.min(low, price(days[i] as List, 3));
        final revealed = window.revealed(i + 1)!;
        expect(revealed.open, price(days.first as List, 1));
        expect(revealed.high, high);
        expect(revealed.low, low);
        expect(revealed.close, price(days[i] as List, 4));
      }
      expect(window.revealed(days.length + 1), isNull);
      expect(window.revealed(days.length)!.close, parent.candle.close);

      rows = [...days.take(2), ...days.skip(3)];
      await expectLater(load(), throwsA(isA<MarketDataException>()));
      final changed = List.of(days.last as List);
      changed[4] = changed[1];
      rows = [...days.take(days.length - 1), changed];
      await expectLater(load(), throwsA(isA<MarketDataException>()));
    }
  });

}
