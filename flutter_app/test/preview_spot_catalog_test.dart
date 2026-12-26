import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
import 'package:tradelab_flutter/chart/chart_price_text_formatter.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_live_candles.dart';

Map<String, Object> row(String base,
        {String quote = 'USDT', String status = 'TRADING', bool spot = true}) =>
    {
      'symbol': '$base$quote',
      'baseAsset': base,
      'quoteAsset': quote,
      'status': status,
      'isSpotTradingAllowed': spot
    };
Uint8List encode(List<Object> rows) =>
    Uint8List.fromList(utf8.encode(jsonEncode({'symbols': rows})));

class _Http extends http.BaseClient {
  _Http(this.rows);
  final List<Map<String, Object>> rows;
  http.BaseRequest? request;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(rows))), 200);
  }
}

class _CatalogTransport extends http.BaseClient {
  _CatalogTransport(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse envelope(int status, Map<String, Object?> body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status);

void main() {
  test('market precision comes from positive unambiguous exact increments', () {
    Map<String, Object> price(String token) =>
        {'filterType': 'PRICE_FILTER', 'tickSize': token};
    final symbols = PreviewSpotCatalog.decode(encode([
      {
        ...row('SHIB'),
        'filters': [
          price('0.00000001'),
          {'filterType': 'LOT_SIZE', 'stepSize': '100.00000000'}
        ]
      },
      {
        ...row('SOL'),
        'filters': [
          price('0.01000000'),
          {'filterType': 'LOT_SIZE', 'stepSize': '0.00005'}
        ]
      },
      {
        ...row('ZERO'),
        'filters': [price('0.000')]
      },
      {
        ...row('AMBIGUOUS'),
        'filters': [price('0.01'), price('0.02')]
      },
      {
        ...row('SCIENTIFIC'),
        'filters': [price('1e-7')]
      },
      {
        ...row('TOOSMALL'),
        'filters': [price('0.0000000000001')]
      },
    ]));
    TradeSymbol of(String base) =>
        symbols.singleWhere((s) => s.code == '${base}USDT');
    expect(of('SHIB').spotPriceDigits, 8);
    expect(of('SHIB').spotQuantityDigits, 0);
    expect(of('SOL').spotPriceDigits, 2);
    expect(of('SOL').spotQuantityDigits, 5);
    for (final base in ['ZERO', 'AMBIGUOUS', 'SCIENTIFIC', 'TOOSMALL']) {
      expect(of(base).spotPriceDigits, isNull);
    }
    final tiny = ChartPriceTextFormatter.displayDigits(.00001234,
        verified: of('SHIB').spotPriceDigits);
    expect(ChartPriceTextFormatter.price(.00001234, tiny), '0.00001234');
    final fallback = ChartPriceTextFormatter.displayDigits(.00001234);
    expect(ChartPriceTextFormatter.price(.00001234, fallback), '0.00001');
    expect(
        ChartPriceTextFormatter.quantity(
            1293.12345, of('SOL').spotQuantityDigits),
        '1,293.12345');
    expect(
        ChartPriceTextFormatter.quantity(1000, of('SHIB').spotQuantityDigits),
        '1,000');
    expect(ChartPriceTextFormatter.quantity(double.nan, 2), '—');
  });

  test('exact lookup admits only the provider-matched active Spot pair',
      () async {
    var sent = 0;
    final service =
        PreviewSpotCatalog(client: _CatalogTransport((request) async {
      sent += 1;
      expect(
          request.url,
          Uri.parse(
              'https://data-api.binance.vision/api/v3/exchangeInfo?symbol=SOLUSDT&showPermissionSets=false'));
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(request.headers.containsKey('X-MBX-APIKEY'), isFalse);
      return envelope(200, {
        'symbols': [row('SOL')]
      });
    }));
    final sol = await service.loadExact('SOLUSDT');
    expect(sol?.code, 'SOLUSDT');
    expect(sol?.admittedPublicSpotFeed, isTrue);
    await expectLater(
        service.loadExact('BINANCE:SOLUSDT'), throwsFormatException);
    await expectLater(service.loadExact('XAUUSD'), throwsFormatException);
    expect(sent, 1);
    service.close();
  });

  test('exact lookup distinguishes absent, disabled, refused and malformed',
      () async {
    Future<TradeSymbol?> fetch(int status, Map<String, Object?> body) async {
      final service = PreviewSpotCatalog(
          client: _CatalogTransport((_) async => envelope(status, body)));
      try {
        return await service.loadExact('SOLUSDT');
      } finally {
        service.close();
      }
    }

    expect(await fetch(400, {'code': -1121, 'msg': 'Invalid symbol.'}), isNull);
    expect(
        await fetch(200, {
          'symbols': [row('SOL', status: 'BREAK')]
        }),
        isNull);
    expect(
        await fetch(200, {
          'symbols': [row('SOL', spot: false)]
        }),
        isNull);
    for (final status in [403, 451, 418, 429]) {
      await expectLater(
          fetch(status, {'code': -1121}),
          throwsA(isA<PreviewSpotCatalogFailure>()
              .having((e) => e.requiresManualRetry, 'pause', isTrue)
              .having(
                  (e) => e.kind,
                  'typed failure',
                  status == 403 || status == 451
                      ? PreviewSpotCatalogFailureKind.access
                      : PreviewSpotCatalogFailureKind.rateLimit)));
    }
    for (final body in <Map<String, Object?>>[
      {
        'symbols': [row('BTC')]
      },
      {
        'symbols': [row('SOL'), row('SOL')]
      },
      {'symbols': []},
      {
        'symbols': [
          {...row('SOL'), 'isSpotTradingAllowed': null}
        ]
      },
      {
        'symbols': [
          {...row('SOL'), 'quoteAsset': 'USDC'}
        ]
      },
    ]) {
      await expectLater(
          fetch(200, body),
          throwsA(isA<PreviewSpotCatalogFailure>().having((e) => e.kind,
              'typed failure', PreviewSpotCatalogFailureKind.invalid)));
    }
    await expectLater(
        fetch(400, {'code': -1000}),
        throwsA(isA<PreviewSpotCatalogFailure>().having((e) => e.kind,
            'typed failure', PreviewSpotCatalogFailureKind.invalid)));
  });

  test('an exact request aborts on deadline and permits a clean second read',
      () async {
    final aborted = Completer<void>();
    var sent = 0;
    final service = PreviewSpotCatalog(
        timeout: const Duration(milliseconds: 30),
        client: _CatalogTransport((req) async {
          if (++sent == 1) {
            await (req as http.AbortableRequest).abortTrigger;
            aborted.complete();
            throw http.RequestAbortedException();
          }
          return envelope(200, {
            'symbols': [row('SOL')]
          });
        }));
    await expectLater(
        service.loadExact('SOLUSDT'),
        throwsA(isA<PreviewSpotCatalogFailure>().having((e) => e.kind,
            'typed failure', PreviewSpotCatalogFailureKind.timeout)));
    await aborted.future.timeout(const Duration(seconds: 1));
    expect((await service.loadExact('SOLUSDT'))?.code, 'SOLUSDT');
    service.close();
  });

  test(
      'active Spot catalog admits a third symbol to its exact public chart stream',
      () {
    final rows = PreviewSpotCatalog.decode(encode([
      row('SOL'),
      row('BTC'),
      row('DELIST', status: 'BREAK'),
      row('ETH', quote: 'USDC'),
      row('FAKE', spot: false),
      {...row('ABC'), 'symbol': 'UNRELATEDUSDT'},
      row('bad/name'),
    ]));
    expect(rows.map((e) => e.code), ['BTCUSDT', 'SOLUSDT']);
    final sol = rows.last;
    expect(sol.admittedPublicSpotFeed, isTrue);
    expect(Preview34LivePair(sol, '1m').endpoint.path, '/ws/solusdt@kline_1m');
    expect(
        Preview34LivePair.supports(
            const TradeSymbol(
                'SOLUSDT', 'SOL', InstrumentKind.crypto, TradeSource.binance),
            '1m'),
        isFalse);
    expect(
        Preview34LivePair.supports(
            const TradeSymbol(
                'SOLUSDT', 'SOL', InstrumentKind.crypto, TradeSource.ctrader,
                spotCatalogAdmitted: true),
            '1m'),
        isFalse);
  });

  test('requested page is bounded and cannot consume a foreign quote',
      () async {
    final items = PreviewSpotCatalog.decode(encode([row('SOL'), row('ETH')]));
    final now = DateTime.utc(2026, 4, 12);
    Map<String, Object> quote(String symbol) => {
          'symbol': symbol,
          'lastPrice': '50.125',
          'priceChangePercent': '-2.25',
          'closeTime': now.millisecondsSinceEpoch,
        };
    final good = _Http([quote('SOLUSDT')]);
    final service = PreviewSpotStats(client: good, clock: () => now);
    final read = await service.loadVisible(items);
    expect(read.keys, ['SOLUSDT']);
    expect(read['SOLUSDT']!.last, 50.125);
    expect(good.request!.url.host, 'data-api.binance.vision');
    expect(
        good.request!.url.queryParameters['symbols'], '["ETHUSDT","SOLUSDT"]');
    expect(good.request!.followRedirects, isFalse);
    expect(good.request!.headers.containsKey('X-MBX-APIKEY'), isFalse);
    service.close();
    final foreign =
        PreviewSpotStats(client: _Http([quote('BTCUSDT')]), clock: () => now);
    await expectLater(
        foreign.loadVisible(items), throwsA(isA<PreviewSpotFailure>()));
    foreign.close();
  });

  test(
      'verified symbol saves and restores without mistaking missing catalog for eligibility',
      () async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final sol = PreviewSpotCatalog.decode(encode([row('SOL')])).single;
    final old =
        WatchlistController(preferenceKey: 'research-catalog-favorites');
    expect(
        old.setPublicMembership(sol, collectionId: null, saved: true), isFalse);
    old.replaceSpotCatalog([sol]);
    expect(
        old.setPublicMembership(sol, collectionId: null, saved: true), isTrue);
    await old.pendingWrites;
    old.dispose();
    final restored =
        WatchlistController(preferenceKey: 'research-catalog-favorites');
    await restored.load();
    expect(restored.visible(favoritesOnly: true).map((s) => s.code),
        isNot(contains('SOLUSDT')));
    restored.replaceSpotCatalog([sol]);
    expect(restored.visible(favoritesOnly: true).map((s) => s.code),
        contains('SOLUSDT'));
    restored.dispose();
  });

  test(
      'duplicates and invalid or oversized catalog cannot partially admit symbols',
      () {
    for (final payload in [
      encode([row('SOL'), row('SOL')]),
      encode([row('ETH', spot: false)]),
      Uint8List(PreviewSpotCatalog.maxBodyBytes + 1),
    ]) {
      expect(() => PreviewSpotCatalog.decode(payload), throwsFormatException);
    }
  });
}
