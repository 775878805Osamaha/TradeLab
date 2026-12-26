import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_discovery.dart';

TradeSymbol spot(String code) =>
    TradeSymbol(code, code, InstrumentKind.crypto, TradeSource.binance,
        spotCatalogAdmitted: true);

void main() {
  test(
      'public search ranks exact pairs, uses admitted identity and excludes broker',
      () {
    final extra = spot('SOLUSDT'), btc = spot('BTCUSDT');
    final index = PreviewMarketDiscovery([
      tradeSymbols.first,
      spot('SOLUPUSDT'),
      spot('BNSOLUSDT'),
      extra,
      btc,
    ]);
    expect(index.search('SOL'), contains(same(extra)));
    expect(index.search('Binance: SOL/USDT').single, same(extra));
    expect(index.search('BTC/USDT').single, same(btc));
    expect(index.search('cTrader:XAUUSD'), isEmpty);
  });

  test(
      'favorites and current watchlist are separate and count only admitted pairs',
      () {
    final index = PreviewMarketDiscovery([spot('SOLUSDT'), spot('BTCUSDT')]);
    final favorites = index.search('',
        category: PreviewMarketCategory.favorites,
        favorites: {'XAUUSD', 'SOLUSDT'},
        watchlist: {'BTCUSDT'});
    expect(favorites.map((s) => s.code), ['SOLUSDT']);
    expect(
        index
            .search('',
                category: PreviewMarketCategory.activeWatchlist,
                favorites: {'SOLUSDT'},
                watchlist: {'BTCUSDT'})
            .single
            .code,
        'BTCUSDT');
    expect(
        index.search('SOL',
            category: PreviewMarketCategory.activeWatchlist,
            favorites: {'SOLUSDT'},
            watchlist: {}),
        isEmpty);
  });

  test('page subscriptions cap at 20 and an empty category is not a fallback',
      () {
    final values = [for (var i = 0; i < 41; i++) spot('T${i}USDT')];
    final page = PreviewMarketDiscovery.page(values, 300);
    expect(page.symbols.single.code, 'T40USDT');
    expect(page.matches, 41);
    expect(page.pages, 3);
    expect(page.index, 2);
    final empty = PreviewMarketDiscovery.page([], 2);
    expect(empty.symbols, isEmpty);
    expect(empty.index, 0);
  });
}
