import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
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

void main() {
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
