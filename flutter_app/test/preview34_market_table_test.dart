import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';

final class _Transport extends http.BaseClient {
  _Transport(this.handle);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handle;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest req) => handle(req);
}

void main() {
  const timestamp = 1760000000000;
  final valid = <String, dynamic>{
    'symbol': 'BTCUSDT',
    'lastPrice': '925.01',
    'priceChangePercent': '-1.25',
    'closeTime': timestamp
  };

  test('ticker represents the provider last and rolling change', () {
    final stat = PreviewMarketStat.decode('BTCUSDT', valid, timestamp + 20);
    expect(stat.last, 925.01);
    expect(stat.changePercent, -1.25);
    expect(stat.freshAt(timestamp + 90001), isFalse);
  });

  test('best bid, ask and spread preserve exact decimal differences', () {
    PreviewMarketStat decode(Object? bid, Object? ask) =>
        PreviewMarketStat.decode('BTCUSDT', {
          ...valid, 'bidPrice': bid, 'askPrice': ask,
        }, timestamp);

    final quote = decode('9999999999999999.000000000000000001',
        '9999999999999999.000000000000000002');
    expect(quote.book?.bid, '9999999999999999.000000000000000001');
    expect(quote.book?.ask, '9999999999999999.000000000000000002');
    expect(quote.book?.spread, '0.000000000000000001');
    expect(decode('124.52', '126.53').book?.spread, '2.01');
    expect(decode('925.0100', '925.01').book?.spread, '0');
    for (final pair in [
      ('2.01', '2.00'), ('0', '1'), ('1e2', '101'),
      (4.1, '4.2'), ('2', null), ('2.4', 'NaN'),
    ]) {
      final invalid = decode(pair.$1, pair.$2);
      expect(invalid.book, isNull);
      expect(invalid.last, 925.01,
          reason: 'Unusable optional book data is not a missing trade price');
    }
  });

  test('weighted price uses same-window turnover and IDs match provider count', () {
    final full = <String, Object?>{
      ...valid,
      'openTime': timestamp - 86400000,
      'openPrice': '928.00',
      'highPrice': '932.00',
      'lowPrice': '920.00',
      'volume': '3.00',
      'quoteVolume': '2775.01000000',
      'weightedAvgPrice': '925.00333333',
      'count': 3,
      'firstId': 7027898056,
      'lastId': 7027898058,
    };
    PreviewSpot24hWindow window([Map<String, Object?> changed = const {}]) =>
        PreviewMarketStat.decode('BTCUSDT', {...full, ...changed}, timestamp)
            .rollingWindow!;
    expect(window().weightedAverage, '925.00333333');
    expect(window().printRange, (first: 7027898056, last: 7027898058));
    for (final bad in [
      '925.00333332', '925.00333335', '999.0', '-1', '9e2', ''
    ]) {
      expect(window({'weightedAvgPrice': bad}).weightedAverage, isNull);
      expect(window({'weightedAvgPrice': bad}).printRange, isNotNull);
    }
    for (final bad in <Object?>[null, '7027898056', -1, 7027898057, 9007199254740992]) {
      expect(window({'firstId': bad}).printRange, isNull);
      expect(window({'firstId': bad}).weightedAverage, '925.00333333');
    }
    final empty = window({
      'count': 0, 'volume': '0', 'quoteVolume': '0',
      'firstId': -1, 'lastId': -1, 'weightedAvgPrice': '0',
    });
    expect(empty.weightedAverage, isNull);
    expect(empty.printRange, isNull);
  });

  test('stale, future, other-symbol and nonnumeric snapshots fail closed', () {
    for (final overrides in [
      {'closeTime': timestamp - 90001},
      {'closeTime': timestamp + 5001},
      {'symbol': 'ETHUSDT'},
      {'lastPrice': 'NaN'},
      {'priceChangePercent': 'Infinity'},
    ]) {
      expect(
          () => PreviewMarketStat.decode(
              'BTCUSDT', {...valid, ...overrides}, timestamp),
          throwsFormatException);
    }
  });

  test(
      'display expires at provider freshness or ten seconds, whichever is first',
      () {
    final stat = PreviewMarketStat.decode('BTCUSDT', valid, timestamp + 89950);
    expect(stat.previewExpiryAt(timestamp + 89950), timestamp + 90001);
    expect(stat.previewExpiryAt(timestamp + 10), timestamp + 10010);
  });

  test('public Spot request never redirects or uses alternate route', () async {
    var sent = 0;
    final ticker = PreviewSpotStats(
      clock: () => DateTime.fromMillisecondsSinceEpoch(timestamp),
      client: _Transport((req) async {
        sent++;
        expect(req, isA<http.AbortableRequest>());
        expect(req.followRedirects, isFalse);
        expect(
            req.url,
            Uri.parse(
                'https://data-api.binance.vision/api/v3/ticker/24hr?symbol=BTCUSDT'));
        expect(req.headers.containsKey('authorization'), isFalse);
        expect(req.headers.containsKey('X-MBX-APIKEY'), isFalse);
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(valid))),
          sent == 1 ? 200 : 451,
        );
      }),
    );
    expect((await ticker.load('BTCUSDT')).last, 925.01);
    await expectLater(ticker.load('BTCUSDT'), throwsA(isA<PreviewSpotFailure>()
        .having((e) => e.kind, 'kind', PreviewSpotFailureKind.access)));
    await expectLater(ticker.load('XAUUSD'), throwsFormatException);
    expect(sent, 2);
    ticker.close();
  });

  test('ticker deadline actually aborts outstanding transport', () async {
    final aborted = Completer<void>();
    final ticker = PreviewSpotStats(
      timeout: const Duration(milliseconds: 30),
      client: _Transport((req) async {
        await (req as http.AbortableRequest).abortTrigger;
        aborted.complete();
        throw http.RequestAbortedException();
      }),
    );
    await expectLater(ticker.load('BTCUSDT'), throwsA(isA<PreviewSpotFailure>()
        .having((e) => e.kind, 'kind', PreviewSpotFailureKind.timeout)));
    await aborted.future.timeout(const Duration(seconds: 1));
    ticker.close();
  });

  test('ticker rejects a body exceeding the bound without a content length',
      () async {
    final ticker = PreviewSpotStats(
        client: _Transport(
      (_) async => http.StreamedResponse(
          Stream.fromIterable([
            List.filled(16000, 32),
            List.filled(500, 32),
          ]),
          200),
    ));
    await expectLater(ticker.load('BTCUSDT'), throwsA(isA<PreviewSpotFailure>()
        .having((e) => e.kind, 'kind', PreviewSpotFailureKind.invalid)));
    ticker.close();
  });

  test('catalog remains allowlisted and searchable across languages and venue',
      () {
    final bitcoin = tradeSymbols.singleWhere((s) => s.code == 'BTCUSDT');
    expect(previewMatches(bitcoin, 'bitcoin'), isTrue);
    expect(previewMatches(bitcoin, 'بيتكوين'), isTrue);
    expect(previewMatches(bitcoin, 'binance'), isTrue);
    expect(previewMatches(bitcoin, 'ctrader'), isFalse);
  });
}
