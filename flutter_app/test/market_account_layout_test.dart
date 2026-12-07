import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/screens/account_screen.dart';
import 'package:tradelab_flutter/screens/markets_screen.dart';

class _FixtureMarket extends MarketController {
  int connections = 0;
  int refreshes = 0;

  @override
  Future<void> connectCTrader() async { connections++; }

  @override
  Future<void> refreshQuotes() async {
    refreshes++;
    cryptoPrices['BTCUSDT'] = 123.45;
    notifyListeners();
  }
}

Widget _phone(Widget child) => MaterialApp(
  home: MediaQuery(
    data: const MediaQueryData(size: Size(320, 800),
      textScaler: TextScaler.linear(1.25)),
    child: Directionality(textDirection: TextDirection.rtl,
      child: Scaffold(body: child)),
  ),
);

void main() {
  testWidgets('watchlist sorts known quotes in both directions and leaves missing prices last',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final market = _FixtureMarket()
      ..cryptoPrices['BTCUSDT'] = 124
      ..cryptoPrices['ETHUSDT'] = 58
      ..forexPrices['XAUUSD'] = double.nan;
    final watchlist = WatchlistController();
    addTearDown(market.dispose);
    addTearDown(watchlist.dispose);
    await tester.pumpWidget(_phone(MarketsScreen(controller: market, watchlist: watchlist)));
    final sort = find.byKey(const Key('watchlist-price-sort'));
    Finder row(String code) => find.byKey(Key('watchlist-row-$code'));
    double y(String code) => tester.getTopLeft(row(code)).dy;
    expect(y('XAUUSD'), lessThan(y('BTCUSDT')));
    await tester.tap(sort);
    await tester.pumpAndSettle();
    expect(y('BTCUSDT'), lessThan(y('ETHUSDT')));
    expect(y('ETHUSDT'), lessThan(y('XAUUSD')));
    final price = find.byKey(const Key('watchlist-quote-BTCUSDT'));
    expect(tester.getTopLeft(sort).dx, closeTo(tester.getTopLeft(price).dx, 12));
    await tester.tap(sort);
    await tester.pumpAndSettle();
    expect(y('ETHUSDT'), lessThan(y('BTCUSDT')));
    expect(y('BTCUSDT'), lessThan(y('XAUUSD')));
    expect(tester.widget<Text>(
      find.byKey(const Key('watchlist-quote-XAUUSD'))).data, '—');
    expect(tester.takeException(), isNull);
  });

  testWidgets('account groups actual provider states with their own actions',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final market = _FixtureMarket();
    addTearDown(market.dispose);
    await tester.pumpWidget(_phone(AccountScreen(
      controller: market, darkMode: false, onDarkModeChanged: (_) {},
    )));
    final ctrader = find.byKey(const Key('account-source-ctrader'));
    final binance = find.byKey(const Key('account-source-binance'));
    final connect = find.descendant(of: ctrader,
      matching: find.byKey(const Key('ctrader-connect')));
    final refresh = find.descendant(of: binance,
      matching: find.byKey(const Key('account-binance-refresh')));
    expect(find.descendant(of: ctrader, matching: find.text('غير مرتبط')), findsOneWidget);
    await tester.scrollUntilVisible(connect.hitTestable(), 150, scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    await tester.tap(connect);
    await tester.pumpAndSettle();
    expect(market.connections, 1);
    expect(market.refreshes, 0);
    await tester.scrollUntilVisible(binance, 160, scrollable: find.byType(Scrollable));
    expect(find.descendant(of: binance, matching: find.text('لا أسعار بعد')), findsOneWidget);
    await tester.scrollUntilVisible(refresh.hitTestable(), 130, scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(market.refreshes, 1);
    expect(find.descendant(of: binance, matching: find.text('أسعار متوفرة')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
