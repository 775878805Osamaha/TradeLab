import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/ctrader_bid_renko.dart';
import 'package:tradelab_flutter/data/market_api.dart';

Future<CTraderBidRenkoSnapshot> witness({
  double second = 1.0002,
  bool wrongAccount = false,
  bool missingAccount = false,
  bool changeScope = false,
  bool singleTickOverflow = false,
  int digits = 4,
  int boxTicks = 1,
  int maxBricks = 30,
  List<(int, int)>? windows,
}) async {
  var active = true;
  final api = MarketApi(client: MockClient((req) async {
    expect(req.headers['authorization'], 'Bearer fixture');
    final args = req.url.queryParameters;
    expect(args['accountId'], '7');
    final p = req.url.path;
    if (p == '/v1/symbols') {
      return http.Response(
          jsonEncode({
            'accountId': '7',
            'symbols': [
              {'symbolId': 41, 'symbolName': 'EURUSD'}
            ],
          }),
          200);
    }
    expect(args['symbolId'], '41');
    if (p == '/v1/symbol-detail') {
      return http.Response(
          jsonEncode({
            'source': 'ctrader',
            'accountId': '7',
            'symbolId': '41',
            'digits': digits,
          }),
          200);
    }
    expect(p, '/v1/ticks');
    final from = int.parse(args['from']!), to = int.parse(args['to']!);
    windows?.add((from, to));
    if (changeScope && from == 100 && to == 101) active = false;
    return http.Response(
        jsonEncode({
          'source': 'ctrader',
          'quoteType': 'bid',
          if (!missingAccount) 'accountId': wrongAccount ? '8' : '7',
          'symbolId': '41',
          'hasMore':
              (from == 100 && to == 103) || (singleTickOverflow && from < 102),
          'ticks': from == 100 && to == 101
              ? [
                  {'timestamp': 100, 'price': 1.0},
                  {'timestamp': 100, 'price': second},
                ]
              : from == 102
                  ? [
                      {'timestamp': 102, 'price': 1.0}
                    ]
                  : [],
        }),
        200);
  }));
  try {
    return await CTraderBidRenko.load(api,
        token: 'fixture',
        accountId: '7',
        symbol: 'EURUSD',
        fromMs: 100,
        toMs: 103,
        boxTicks: boxTicks,
        maxBricks: maxBricks, assertCurrent: () {
      if (!active) throw StateError('scope retired');
    });
  } finally {
    api.close();
  }
}

void main() {
  test(
      'account-verified split pages produce exact ordinals and raw BID provenance',
      () async {
    final windows = <(int, int)>[];
    final result = await witness(windows: windows);
    expect(windows, [(100, 103), (100, 101), (102, 103)]);
    expect(
        (result.digits, result.accountId, result.symbol), (4, '7', 'EURUSD'));
    expect(result.ticks.map((event) => (event.timestamp, event.bid)),
        [(100, 1.0), (100, 1.0002), (102, 1.0)]);
    expect(
        result.bricks.map((brick) => (
              brick.openTicks,
              brick.closeTicks,
              brick.sourceOrdinal,
              brick.sourceUtcMs,
            )),
        [
          (10000, 10001, 1, 100),
          (10001, 10002, 1, 100),
          (10001, 10000, 2, 102)
        ]);
    expect(result.bricks.clear, throwsUnsupportedError);
    expect(result.ticks.clear, throwsUnsupportedError);
  });

  test(
      'strict account echo, incomplete singleton, and retired scope fail closed',
      () async {
    await expectLater(
        witness(wrongAccount: true), throwsA(isA<MarketDataException>()));
    await expectLater(
        witness(missingAccount: true), throwsA(isA<MarketDataException>()));
    await expectLater(
        witness(singleTickOverflow: true), throwsA(isA<MarketDataException>()));
    final windows = <(int, int)>[];
    await expectLater(
        witness(changeScope: true, windows: windows), throwsStateError);
    expect(windows, [(100, 103), (100, 101)]);
  });

  test('precision mismatch is rejected, never rounded onto the broker grid',
      () async {
    await expectLater(
        witness(second: 1.00021), throwsA(isA<MarketDataException>()));
    await expectLater(witness(second: 1.0002000000000002),
        throwsA(isA<MarketDataException>()));
    final exact = await witness(digits: 7, boxTicks: 1000);
    expect(
        exact.bricks.map((b) => b.closeTicks), [10001000, 10002000, 10000000]);
  });
}
