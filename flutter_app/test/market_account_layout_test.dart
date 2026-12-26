import 'package:flutter_localizations/flutter_localizations.dart';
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
  Future<void> connectCTrader() async {
    connections++;
  }

  @override
  Future<void> refreshQuotes() async {
    refreshes++;
    cryptoPrices['BTCUSDT'] = 123.45;
    notifyListeners();
  }
}

Widget _phone(Widget child, {String language = 'ar'}) => MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(320, 800), textScaler: TextScaler.linear(1.25)),
        child: Directionality(
            textDirection:
                language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(body: child)),
      ),
    );

void main() {
  testWidgets(
      'watchlist sorts known quotes in both directions and leaves missing prices last',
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
    await tester.pumpWidget(
        _phone(MarketsScreen(controller: market, watchlist: watchlist)));
    final sort = find.byKey(const Key('watchlist-price-sort'));
    Finder row(String code) => find.byKey(Key('watchlist-row-$code'));
    double y(String code) => tester.getTopLeft(row(code)).dy;
    expect(y('XAUUSD'), lessThan(y('BTCUSDT')));
    await tester.tap(sort);
    await tester.pumpAndSettle();
    expect(y('BTCUSDT'), lessThan(y('ETHUSDT')));
    expect(y('ETHUSDT'), lessThan(y('XAUUSD')));
    final price = find.byKey(const Key('watchlist-quote-BTCUSDT'));
    expect(
        tester.getTopLeft(sort).dx, closeTo(tester.getTopLeft(price).dx, 12));
    await tester.tap(sort);
    await tester.pumpAndSettle();
    expect(y('ETHUSDT'), lessThan(y('BTCUSDT')));
    expect(y('BTCUSDT'), lessThan(y('XAUUSD')));
    expect(
        tester
            .widget<Text>(find.byKey(const Key('watchlist-quote-XAUUSD')))
            .data,
        '—');
    expect(tester.takeException(), isNull);
  });

  for (final language in ['ar', 'en']) {
    testWidgets(
        'account groups actual provider states with their own actions: $language',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final market = _FixtureMarket();
      addTearDown(market.dispose);
      await tester.pumpWidget(_phone(
          AccountScreen(
            controller: market,
            darkMode: false,
            onDarkModeChanged: (_) {},
          ),
          language: language));
      final ctrader = find.byKey(const Key('account-source-ctrader'));
      final binance = find.byKey(const Key('account-source-binance'));
      final connect = find.descendant(
          of: ctrader, matching: find.byKey(const Key('ctrader-connect')));
      final refresh = find.descendant(
          of: binance,
          matching: find.byKey(const Key('account-binance-refresh')));
      expect(find.text(language == 'ar' ? 'وضع القراءة فقط' : 'Read-only mode'),
          findsOneWidget);
      expect(
          find.descendant(
              of: ctrader,
              matching:
                  find.text(language == 'ar' ? 'غير مرتبط' : 'Not connected')),
          findsOneWidget);
      await tester.scrollUntilVisible(connect.hitTestable(), 150,
          scrollable: find.byType(Scrollable));
      await tester.pumpAndSettle();
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(market.connections, 1);
      expect(market.refreshes, 0);
      await tester.scrollUntilVisible(binance, 160,
          scrollable: find.byType(Scrollable));
      expect(
          find.descendant(
              of: binance,
              matching: find
                  .text(language == 'ar' ? 'لا أسعار بعد' : 'No quotes yet')),
          findsOneWidget);
      await tester.scrollUntilVisible(refresh.hitTestable(), 130,
          scrollable: find.byType(Scrollable));
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(market.refreshes, 1);
      expect(
          find.descendant(
              of: binance,
              matching: find.text(
                  language == 'ar' ? 'أسعار متوفرة' : 'Quotes available')),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
