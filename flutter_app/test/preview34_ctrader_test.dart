import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ctrader.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _root = 'https://preview.market.example';
const _prefix = '/auth/ctrader/preview34';
const _session = 'fixture.iv.mac';
final _gold = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
final _btc = tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT');
final _now = DateTime.utc(2026, 1, 12, 13);
final _return = Uri.parse(
    '$_root/tradelab-preview34/ctrader-return#ticket=synthetic.iv.mac');

http.Response _json(Object value) => http.Response(jsonEncode(value), 200);
http.Response _ready() => _json({
      'enabled': true,
      'protocol': 'tradelab.preview34.ctrader.v1',
      'scope': 'accounts',
      'readOnly': true,
    });

void main() {
  test('disconnect from a phase listener cannot open an external browser',
      () async {
    for (final phase in [
      Preview34CTraderPhase.checking,
      Preview34CTraderPhase.authorizing,
    ]) {
      var checks = 0;
      var requests = 0;
      var launches = 0;
      final c = Preview34CTrader(
        dedicatedOrigin: _root,
        verifiedAppLink: (_) async {
          checks++;
          return true;
        },
        launch: (_) async {
          launches++;
          return true;
        },
        client: MockClient((_) async {
          requests++;
          return _ready();
        }),
      );
      addTearDown(c.dispose);
      c.addListener(() {
        if (c.phase == phase) c.disconnect();
      });
      await c.connect();
      expect(c.phase, Preview34CTraderPhase.disconnected);
      expect(c.canRead, isFalse);
      expect(launches, 0);
      expect(checks, phase == Preview34CTraderPhase.checking ? 0 : 1);
      expect(requests, phase == Preview34CTraderPhase.checking ? 0 : 1);
    }
  });

  test(
      'no configured or verified isolated link initiates no HTTP or browser flow',
      () async {
    for (final (origin, verified) in [
      ('', true),
      ('https://tradelab-vercel-gateway.vercel.app', true),
      ('https://preview.market.example:444', true),
      ('$_root/wrong', true),
      (_root, false),
    ]) {
      final c = Preview34CTrader(
        dedicatedOrigin: origin,
        verifiedAppLink: (_) async => verified,
        launch: (_) async => throw StateError('Unexpected browser launch'),
        client: MockClient((_) async => throw StateError('Unexpected HTTP')),
      );
      addTearDown(c.dispose);
      await c.connect();
      expect(
          c.phase,
          origin == _root
              ? Preview34CTraderPhase.rejected
              : Preview34CTraderPhase.unavailable);
      expect(c.canRead, isFalse);
    }
  });

  test(
      'only an intentional verified read-only lease and selected account load XAUUSD',
      () async {
    var requestCount = 0;
    final calls = <String>[];
    Uri? browser;
    final pageQuery = <Map<String, String>>[];
    Completer<http.Response>? olderPending;
    final c = Preview34CTrader(
      dedicatedOrigin: _root,
      verifiedAppLink: (host) async {
        expect(host, 'preview.market.example');
        return true;
      },
      launch: (uri) async {
        browser = uri;
        return true;
      },
      clock: () => _now,
      client: MockClient((request) async {
        requestCount++;
        calls.add(request.url.path);
        expect(request.url.origin, _root);
        expect(request.followRedirects, false);
        if (request.url.path == '$_prefix/readiness') {
          expect(request.headers['authorization'], isNull);
          return _ready();
        }
        if (request.url.path == '$_prefix/redeem') {
          final args = jsonDecode(request.body) as Map;
          expect(args['ticket'], 'synthetic.iv.mac');
          final challenge = base64Url
              .encode(sha256
                  .convert(ascii.encode(args['verifier'] as String))
                  .bytes)
              .replaceAll('=', '');
          expect(challenge, browser!.queryParameters['challenge']);
          expect(request.headers['authorization'], isNull);
          return _json({'sessionToken': _session, 'permission': 'read_only'});
        }
        expect(request.headers['authorization'], 'Bearer $_session');
        if (request.url.path == '/v1/accounts') {
          return _json({
            'accounts': [
              {'accountId': '7', 'isLive': false}
            ]
          });
        }
        expect(request.url.queryParameters['accountId'], '7');
        if (request.url.path == '/v1/symbols') {
          return _json({
            'accountId': '7',
            'symbols': [
              {'symbolName': 'XAU/USD', 'symbolId': 42},
              {'symbolName': 'US500', 'symbolId': 81},
              {'symbolName': 'US100', 'symbolId': 83},
              {'symbolName': 'US100', 'symbolId': 84},
              {'symbolName': 'DE40', 'symbolId': 85, 'archived': true},
              {'symbolName': 'JP225.cash', 'symbolId': 88}
            ],
          });
        }
        expect(request.url.path, '/v1/candles');
        expect(request.url.queryParameters['symbolId'], '42');
        final parameters = request.url.queryParameters;
        final more = const {'M2': 2, 'M4': 4, 'M10': 10, 'H12': 720};
        final minutes = more[parameters['period']];
        if (minutes != null) {
          final width = minutes * 60000;
          final before = _now.millisecondsSinceEpoch ~/ width * width;
          final earlier = parameters['page'] == 'older';
          final open = before - (earlier ? 2 : 1) * width;
          expect(parameters['count'], earlier ? '128' : '900');
          expect(parameters['to'], earlier ? '${before - width - 1}' : '${_now.millisecondsSinceEpoch}');
          return _json({
            'accountId': '7', 'source': 'ctrader', 'symbolId': '42',
            'period': parameters['period'], 'hasMore': false,
            if (earlier) 'queryMode': 'count_back',
            'candles': [{'timestamp': open, 'open': 2, 'high': 3,
              'low': 1, 'close': 2, 'volume': 1}],
          });
        }
        expect(parameters['period'], 'M5');
        pageQuery.add(parameters);
        final older = parameters['count'] == '128';
        final anchor = _now.millisecondsSinceEpoch - 300000;
        if (older) {
          expect(parameters['to'], '${anchor - 1}');
          expect(parameters['page'], 'older');
        } else {
          expect(parameters['page'], isNull);
        }
        final response = _json({
          'accountId': '7',
          'source': 'ctrader',
          'symbolId': '42',
          'period': 'M5',
          'hasMore': false,
          if (older) 'queryMode': 'count_back',
          'candles': [
            {
              // Broker gaps need not be session closures; don't invent rows.
              'timestamp': older ? anchor - 900000 : anchor,
              'open': 2200,
              'high': 2204,
              'low': 2199,
              'close': 2203,
              'volume': 13,
            }
          ],
        });
        final held = olderPending;
        if (older && held != null) return held.future;
        return response;
      }),
    );
    addTearDown(c.dispose);
    await c.acceptReturn(_return);
    expect(requestCount, 0);
    await c.connect();
    expect(c.phase, Preview34CTraderPhase.authorizing);
    expect(browser?.queryParameters.keys, ['challenge']);
    await c.acceptReturn(
        Uri.parse('tradelabflutter://ctrader#ticket=synthetic.iv.mac'));
    await c.acceptReturn(Uri.parse(
        '$_root/tradelab-preview34/ctrader-return#ticket=x.y.z&ticket=a.b.c'));
    expect(requestCount, 1);
    await Future.wait([c.acceptReturn(_return), c.acceptReturn(_return)]);
    expect(c.phase, Preview34CTraderPhase.selecting);
    expect(c.canRead, false);
    expect(c.accountOptions.single.live, false);
    await expectLater(c.load(_gold, '5m'), throwsFormatException);
    c.selectAccount(12);
    expect(c.canRead, false);
    c.selectAccount(0);
    expect(c.canRead, true);
    final indices = await c.supportedIndices();
    expect(indices.map((symbol) => symbol.code), ['US500']);
    expect(indices.single.kind, InstrumentKind.equityIndex);
    expect(indices.single.source, TradeSource.ctrader);
    await expectLater(c.load(_btc, '5m'), throwsFormatException);
    await expectLater(c.load(_gold, '1D'), throwsFormatException);
    final fixture = await c.load(_gold, '5m');
    expect(fixture.symbol, 'CTRADER:XAUUSD');
    expect(fixture.timeframe, '5');
    expect(fixture.candles.single.candle.close, 2203);
    expect(fixture.candles.single.closeUtcMs, _now.millisecondsSinceEpoch);
    expect(calls, [
      '$_prefix/readiness',
      '$_prefix/redeem',
      '/v1/accounts',
      '/v1/symbols',
      '/v1/candles',
    ]);
    final anchor = fixture.candles.first.openUtcMs;
    final older = await c.load(_gold, '5m', beforeUtcMs: anchor);
    expect(older.symbol, fixture.symbol);
    expect(older.candles.single.closeUtcMs, anchor - 600000);
    expect(pageQuery.map((entry) => entry['count']), ['900', '128']);
    await expectLater(
      c.load(_gold, '5m', beforeUtcMs: anchor + 1), throwsFormatException,
    );
    expect(pageQuery, hasLength(2));
    for (final (interval, minutes) in [
      ('2m', 2), ('4m', 4), ('10m', 10), ('12h', 720),
    ]) {
      expect(c.supports(_gold, interval), isTrue, reason: interval);
      expect(c.supports(_btc, interval), isFalse);
      final current = await c.load(_gold, interval);
      final first = current.candles.single.openUtcMs;
      final older = await c.load(_gold, interval, beforeUtcMs: first);
      expect(current.timeframe, '$minutes');
      expect(older.candles.single.closeUtcMs, first);
    }

    final deferredPage = Completer<http.Response>();
    olderPending = deferredPage;
    final pending = c.load(_gold, '5m', beforeUtcMs: anchor);
    final failure = expectLater(pending, throwsFormatException);
    await Future<void>.delayed(Duration.zero);
    expect(pageQuery, hasLength(3));
    c.disconnect();
    deferredPage.complete(_json({
      'accountId': '7', 'source': 'ctrader', 'symbolId': '42',
      'period': 'M5', 'hasMore': false, 'queryMode': 'count_back',
      'candles': [{
        'timestamp': anchor - 900000,
        'open': 2200, 'high': 2204, 'low': 2199, 'close': 2203, 'volume': 13,
      }],
    }));
    await failure;
    expect(c.canRead, false);
    expect(c.accountOptions, isEmpty);
    await expectLater(c.load(_gold, '5m'), throwsFormatException);
  });

  test(
      'strict permission, redirects and production session headers are rejected',
      () async {
    for (final response in [
      _json({'sessionToken': _session, 'permission': 'trading'}),
      _json({
        'sessionToken': _session,
        'permission': 'read_only',
        'refresh': 'bad'
      }),
      http.Response('', 302, headers: {'location': 'https://wrong.example'}),
      http.Response(
          '{"sessionToken":"fixture.iv.mac","permission":"read_only"}', 200,
          headers: {'x-tradelab-session': 'unexpected'}),
    ]) {
      var calls = 0;
      final c = Preview34CTrader(
        dedicatedOrigin: _root,
        verifiedAppLink: (_) async => true,
        launch: (_) async => true,
        client: MockClient((request) async {
          calls++;
          expect(calls, lessThanOrEqualTo(2));
          return request.url.path == '$_prefix/readiness' ? _ready() : response;
        }),
      );
      addTearDown(c.dispose);
      await c.connect();
      await c.acceptReturn(_return);
      expect(c.phase, Preview34CTraderPhase.rejected);
      expect(c.canRead, false);
      expect(calls, 2);
    }
  });

  test('disconnect rejects a late lease and never queries accounts', () async {
    final responded = Completer<http.Response>();
    final sent = Completer<void>();
    final c = Preview34CTrader(
      dedicatedOrigin: _root,
      verifiedAppLink: (_) async => true,
      launch: (_) async => true,
      client: MockClient((request) async {
        if (request.url.path == '$_prefix/readiness') return _ready();
        expect(request.url.path, '$_prefix/redeem');
        sent.complete();
        return responded.future;
      }),
    );
    addTearDown(c.dispose);
    await c.connect();
    final pending = c.acceptReturn(_return);
    await sent.future;
    c.disconnect();
    responded
        .complete(_json({'sessionToken': _session, 'permission': 'read_only'}));
    await pending;
    expect(c.phase, Preview34CTraderPhase.disconnected);
    expect(c.accountOptions, isEmpty);
  });

  testWidgets(
      'gold chart pages on the read-only account, never Binance or a retired lease',
      (tester) async {
    final calls = <String>[];
    final oldCutoffs = <int>[];
    final deferred = Completer<http.Response>();
    final firstOpen = _now.millisecondsSinceEpoch - 300000;
    http.Response olderPage(int timestamp) => _json({
          'accountId': '7', 'source': 'ctrader', 'symbolId': '42',
          'period': 'M5', 'hasMore': false, 'queryMode': 'count_back',
          'candles': [{
            'timestamp': timestamp,
            'open': 2192, 'high': 2195, 'low': 2189, 'close': 2190,
          }],
        });
    final client = Preview34CTrader(
      dedicatedOrigin: _root,
      verifiedAppLink: (_) async => true,
      launch: (_) async => true,
      clock: () => _now,
      client: MockClient((request) async {
        calls.add(request.url.path);
        if (request.url.path == '/v1/candles' &&
            request.url.queryParameters['page'] == 'older') {
          final args = request.url.queryParameters;
          expect(args['accountId'], '7');
          expect(args['symbolId'], '42');
          expect(args['period'], 'M5');
          expect(args['count'], '128');
          expect(request.headers['authorization'], 'Bearer $_session');
          oldCutoffs.add(int.parse(args['to']!));
          return oldCutoffs.length == 1
              ? olderPage(firstOpen - 900000)
              : deferred.future;
        }
        return switch (request.url.path) {
          '$_prefix/readiness' => _ready(),
          '$_prefix/redeem' =>
            _json({'sessionToken': _session, 'permission': 'read_only'}),
          '/v1/accounts' => _json({
              'accounts': [
                {'accountId': '7'}
              ]
            }),
          '/v1/symbols' => _json({
              'accountId': '7',
              'symbols': [
                {'symbolName': 'XAUUSD', 'symbolId': 42}
              ],
            }),
          '/v1/candles' => _json({
              'accountId': '7',
              'source': 'ctrader',
              'symbolId': '42',
              'period': 'M5',
              'hasMore': false,
              'candles': [
                {
                  'timestamp': _now.millisecondsSinceEpoch - 300000,
                  'open': 2200,
                  'high': 2205,
                  'low': 2199,
                  'close': 2203,
                }
              ],
            }),
          _ => throw StateError('Unexpected route'),
        };
      }),
    );
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(client.dispose);
    addTearDown(symbols.dispose);
    final requestedBinance = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      cTrader: client,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (symbol, _) async {
        requestedBinance.add(symbol.code);
        throw const FormatException('Public test only');
      },
    ))));
    symbols.value = _gold;
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Select a verified read-only account'),
        findsOneWidget);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.runAsync(() async {
      await client.connect();
      await client.acceptReturn(_return);
    });
    await tester.pump();
    expect(client.phase, Preview34CTraderPhase.selecting);
    expect(calls, isNot(contains('/v1/candles')));
    await tester.runAsync(() async {
      client.selectAccount(0);
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    for (var i = 0;
        i < 20 && find.byType(PineWorkspaceChart).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    final chart =
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(chart.fullWitnessLabel, contains('CTRADER:XAUUSD'));
    expect(chart.historicalCandles.single.candle.close, 2203);
    expect(requestedBinance, ['BTCUSDT']);
    await tester.tap(find.byKey(const Key('preview34-interval')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview34-interval-option-10m')), findsOneWidget);
    expect(find.byKey(const Key('preview34-interval-option-12h')), findsOneWidget);
    expect(find.byKey(const Key('preview34-interval-option-2h')), findsNothing);
    expect(find.byKey(const Key('preview34-interval-option-1D')), findsNothing);
    await tester.tap(find.byKey(const Key('preview34-interval-option-5m')));
    await tester.pumpAndSettle();
    final latestRow = chart.historicalCandles.single;
    await tester.runAsync(() async {
      chart.onRequestOlderHistory!();
      chart.onRequestOlderHistory!();
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    for (var i = 0; i < 20; i++) {
      await tester.pump();
      final latest = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      if (latest.historicalCandles.length == 2) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    final paged = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(oldCutoffs, [firstOpen - 1]);
    expect(paged.historicalCandles.first.openUtcMs, firstOpen - 900000);
    expect(paged.historicalCandles.first.candle.close, 2190);
    expect(paged.historicalCandles.last, same(latestRow));
    expect(paged.confirmedLiveIntervalMs, isNull);
    expect(requestedBinance, ['BTCUSDT']);

    await tester.runAsync(() async {
      paged.onRequestOlderHistory!();
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    expect(oldCutoffs, [firstOpen - 1, firstOpen - 900001]);
    client.disconnect();
    await tester.pump();
    await tester.runAsync(() async {
      deferred.complete(olderPage(firstOpen - 1800000));
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    await tester.pump();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(find.textContaining('Select a verified read-only account'),
        findsOneWidget);
    expect(requestedBinance, ['BTCUSDT']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

