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
              {'symbolName': 'XAU/USD', 'symbolId': 42}
            ],
          });
        }
        expect(request.url.path, '/v1/candles');
        expect(request.url.queryParameters['symbolId'], '42');
        expect(request.url.queryParameters['period'], 'M5');
        return _json({
          'accountId': '7',
          'source': 'ctrader',
          'symbolId': '42',
          'period': 'M5',
          'hasMore': false,
          'candles': [
            {
              'timestamp': _now.millisecondsSinceEpoch - 300000,
              'open': 2200,
              'high': 2204,
              'low': 2199,
              'close': 2203,
              'volume': 13,
            }
          ],
        });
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
    c.disconnect();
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
      'selected read-only account drives only the gold chart and disconnect blanks it',
      (tester) async {
    final calls = <String>[];
    final client = Preview34CTrader(
      dedicatedOrigin: _root,
      verifiedAppLink: (_) async => true,
      launch: (_) async => true,
      clock: () => _now,
      client: MockClient((request) async {
        calls.add(request.url.path);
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
    client.disconnect();
    await tester.pump();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(find.textContaining('Select a verified read-only account'),
        findsOneWidget);
    expect(requestedBinance, ['BTCUSDT']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
