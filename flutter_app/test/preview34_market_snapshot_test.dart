import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';

void main() {
  TradeSymbol select(String code) =>
      tradeSymbols.firstWhere((s) => s.code == code);
  final btc = select('BTCUSDT'),
      eth = select('ETHUSDT'),
      gold = select('XAUUSD');
  const now = 1710000000000;
  test(
    'a table snapshot shares order, validity and display data at one clock',
    () {
      final rows = previewMarketSnapshot(
        [gold, btc, eth],
        {
          'BTCUSDT': const PreviewMarketStat('BTCUSDT', 40000, 2, now - 90000),
          'ETHUSDT': const PreviewMarketStat('ETHUSDT', 2000, -1, now),
          'XAUUSD': const PreviewMarketStat('XAUUSD', 2400, 10, now),
        },
        now,
        sort: PreviewMarketSort.price,
        descending: false,
      );
      expect(rows.map((r) => r.symbol.code), ['ETHUSDT', 'BTCUSDT', 'XAUUSD']);
      expect(rows.map((r) => r.stat?.last), [2000, 40000, null]);
    },
  );

  test(
    'rejects crossed symbols, stale and invalid fields in either sort order',
    () {
      final quotes = {
        'BTCUSDT': const PreviewMarketStat('ETHUSDT', 90000, 99, now),
        'ETHUSDT': const PreviewMarketStat('ETHUSDT', 2000, -1, now - 90001),
        'XAUUSD': const PreviewMarketStat('XAUUSD', 2400, 10, now),
      };
      for (final descending in [true, false]) {
        final got = previewMarketSnapshot(
          [gold, eth, btc],
          quotes,
          now,
          sort: PreviewMarketSort.change,
          descending: descending,
        );
        expect(got.map((r) => r.symbol.code), ['BTCUSDT', 'ETHUSDT', 'XAUUSD']);
        expect(got.every((r) => r.stat == null), isTrue);
      }
    },
  );

  test('listed order is stable, including rows without a provider quote', () {
    final original = [eth, gold, btc];
    final rows = previewMarketSnapshot(
      original,
      {},
      now,
      sort: PreviewMarketSort.listed,
      descending: true,
    );
    expect(rows.map((r) => r.symbol), original);
    expect(() => rows.clear(), throwsUnsupportedError);
  });

  testWidgets('watchlist restores compact quote layout after a fresh controller',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = WatchlistController();
    final restored = WatchlistController();
    addTearDown(first.dispose);
    addTearDown(restored.dispose);
    Future<void> mount(WatchlistController watch) => tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Preview34Markets(
        watch: watch, quotes: const {}, refreshing: false,
        onRefresh: () {}, onSelected: (_) {},
      ))),
    );
    const header = Key('preview34-market-column-price');
    await mount(first);
    expect(find.byKey(header), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview34-market-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('preview34-market-layout-mode')));
    await tester.pumpAndSettle();
    expect(find.byKey(header), findsNothing);
    await first.pendingWrites;
    await tester.pumpWidget(const SizedBox.shrink());
    await mount(restored);
    expect(find.byKey(header), findsOneWidget);
    await restored.load();
    await tester.pump();
    expect(find.byKey(header), findsNothing,
        reason: 'async preferences redraw headers and compact quote rows');
    expect(find.byKey(const ValueKey('preview34-compact-BTCUSDT')), findsOneWidget);
  });

  testWidgets('watchlist restores numeric sort column and direction',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = WatchlistController();
    final restored = WatchlistController();
    addTearDown(first.dispose);
    addTearDown(restored.dispose);
    final fresh = DateTime.now().millisecondsSinceEpoch;
    Future<void> mount(WatchlistController watch) => tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Preview34Markets(
        watch: watch, quotes: {
          'BTCUSDT': PreviewMarketStat('BTCUSDT', 8, 3, fresh),
          'ETHUSDT': PreviewMarketStat('ETHUSDT', 2, -1, fresh),
        }, refreshing: false, onRefresh: () {}, onSelected: (_) {},
      ))),
    );
    final header = find.byKey(const Key('preview34-market-column-price'));
    double row(String code) => tester.getTopLeft(
        find.byKey(ValueKey('preview34-market-row-$code'))).dy;
    await mount(first);
    await tester.tap(header);
    await tester.pump();
    await tester.tap(header);
    await tester.pump();
    expect(row('ETHUSDT'), lessThan(row('BTCUSDT')));
    await first.pendingWrites;
    await tester.pumpWidget(const SizedBox.shrink());
    await mount(restored);
    await restored.load();
    await tester.pump();
    expect(tester.widget<PreviewAction>(header).label, contains('Ascending'));
    expect(row('ETHUSDT'), lessThan(row('BTCUSDT')));
    expect(row('XAUUSD'), greaterThan(row('BTCUSDT')),
        reason: 'unavailable quote stays last despite ascending direction');
  });

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets(
      'market columns remain aligned at 320 dp in ${locale.languageCode}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 780);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final watch = WatchlistController();
        addTearDown(watch.dispose);
        String? selected;
        final fresh = DateTime.now().millisecondsSinceEpoch;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: const TextScaler.linear(1.25)),
                    child: Preview34Markets(
                      watch: watch,
                      quotes: {
                        'BTCUSDT': PreviewMarketStat(
                          'BTCUSDT',
                          120001.58,
                          9.82,
                          fresh,
                        ),
                        'ETHUSDT': PreviewMarketStat(
                          'ETHUSDT',
                          2000,
                          -12.5,
                          fresh,
                        ),
                        'XAUUSD': PreviewMarketStat('XAUUSD', 3300, 10, fresh),
                      },
                      refreshing: false,
                      onRefresh: () {},
                      onSelected: (symbol) => selected = symbol.code,
                    ),
                  );
                },
              ),
            ),
          ),
        );
        Finder key(String s) => find.byKey(ValueKey(s));
        final priceHeader = tester.getRect(
          key('preview34-market-column-price'),
        );
        final changeHeader = tester.getRect(
          key('preview34-market-column-change'),
        );
        for (final code in ['BTCUSDT', 'ETHUSDT', 'XAUUSD']) {
          final row = key('preview34-market-row-$code');
          final price = tester.getRect(key('preview34-price-$code'));
          final change = tester.getRect(key('preview34-change-$code'));
          expect(
            (price.left, price.right),
            (priceHeader.left, priceHeader.right),
          );
          expect(
            (change.left, change.right),
            (changeHeader.left, changeHeader.right),
          );
          expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
          expect(
            tester.getSize(key('preview34-favorite-$code')),
            const Size(48, 48),
          );
        }
        expect(find.text('3300.00'), findsNothing);
        expect(find.text('120001.58'), findsOneWidget);
        final price = tester.widget<Text>(find.text('120001.58'));
        expect(
          price.style?.fontFeatures,
          contains(const FontFeature.tabularFigures()),
        );
        expect(price.textDirection, TextDirection.ltr);
        await tester.tap(key('preview34-market-column-price'));
        await tester.pump();
        expect(
          tester.getTopLeft(key('preview34-market-row-BTCUSDT')).dy,
          lessThan(tester.getTopLeft(key('preview34-market-row-ETHUSDT')).dy),
        );
        await tester.tap(key('market-BTCUSDT'));
        expect(selected, 'BTCUSDT');
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
        'quote changes preserve market geometry in ${locale.languageCode}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      final fresh = DateTime.now().millisecondsSinceEpoch;
      final quotes = ValueNotifier<Map<String, PreviewMarketStat>>({});
      addTearDown(quotes.dispose);
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.25)),
          child: child!,
        ),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: quotes,
            builder: (context, value, _) => Preview34Markets(
              watch: watch,
              quotes: value,
              refreshing: false,
              onRefresh: () {},
              onSelected: (_) {},
            ),
          ),
        ),
      ));
      Rect box(String id) => tester.getRect(find.byKey(ValueKey(id)));
      (double, double) edges(String id) {
        final bounds = box(id);
        return (bounds.left, bounds.right);
      }

      final price = edges('preview34-market-column-price');
      final change = edges('preview34-market-column-change');
      final favorite = box('preview34-favorite-BTCUSDT');
      expect(price, isNot(change));
      expect(favorite.size, const Size(48, 48));
      void expectStableGeometry() {
        for (final symbol in ['BTCUSDT', 'ETHUSDT', 'XAUUSD']) {
          expect(edges('preview34-price-$symbol'), price);
          expect(edges('preview34-change-$symbol'), change);
        }
        expect(box('preview34-favorite-BTCUSDT'), favorite);
      }

      expectStableGeometry();
      quotes.value = {
        'BTCUSDT': PreviewMarketStat('BTCUSDT', 120001.58, -25.78, fresh),
        'XAUUSD': PreviewMarketStat('XAUUSD', 3300, 1, fresh),
      };
      await tester.pump();
      expectStableGeometry();
      expect(find.text('120001.58'), findsOneWidget);
      expect(find.text('-25.78%'), findsOneWidget);
      expect(find.text('3300.00'), findsNothing); // cTrader is not activated.
      quotes.value = {
        'BTCUSDT': PreviewMarketStat('BTCUSDT', 120001.58, -25.78, 1),
      };
      await tester.pump();
      expectStableGeometry();
      expect(find.text('120001.58'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (locale, brightness) in [
    (const Locale('en'), Brightness.light),
    (const Locale('ar'), Brightness.dark),
  ]) {
    testWidgets(
        'venue-aware search and empty recovery in ${locale.languageCode}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 560);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      String? selected;
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(brightness),
        home: Scaffold(
            body: Preview34Markets(
          watch: watch,
          quotes: const {},
          refreshing: false,
          onRefresh: () {},
          onSelected: (symbol) => selected = symbol.code,
        )),
      ));
      await tester.pumpAndSettle();
      Finder key(String k) => find.byKey(Key(k));
      final search = find.byType(TextField);
      await tester.enterText(search, 'Gold');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(selected, isNull, reason: 'descriptive matches must stay in search');
      expect(key('preview34-market-row-XAUUSD'), findsOneWidget);
      await tester.enterText(search, 'cTrader:XAU/USD');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(selected, 'XAUUSD');
      selected = null;
      await tester.enterText(search, 'cTrader:XAU/USD');
      await tester.pumpAndSettle();
      expect(key('preview34-market-row-XAUUSD'), findsOneWidget);
      expect(key('preview34-market-row-BTCUSDT'), findsNothing);
      await tester.tap(key('market-XAUUSD'));
      expect(selected, 'XAUUSD');

      selected = null;
      await tester.enterText(search, 'Binance:XAU/USD');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(selected, isNull);
      expect(key('preview34-market-empty'), findsOneWidget);
      expect(key('preview34-market-row-XAUUSD'), findsNothing);
      await tester.tap(key('preview34-market-clear-filters'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller?.text, isEmpty);
      expect(key('preview34-market-row-XAUUSD'), findsOneWidget);
      expect(key('preview34-market-row-BTCUSDT'), findsOneWidget);

      await tester.tap(key('preview34-market-favorites-filter'));
      await tester.pumpAndSettle();
      expect(key('preview34-market-row-XAUUSD'), findsOneWidget);
      expect(key('preview34-market-row-BTCUSDT'), findsNothing);
      await tester.tap(key('preview34-favorite-XAUUSD'));
      await tester.pumpAndSettle();
      await tester.tap(key('preview34-favorite-EURUSD'));
      await tester.pumpAndSettle();
      expect(
          find.text(locale.languageCode == 'ar'
              ? 'لا توجد رموز مفضلة'
              : 'No favorites yet'),
          findsOneWidget);
      await tester.tap(key('preview34-market-clear-filters'));
      await tester.pumpAndSettle();
      expect(key('preview34-market-row-BTCUSDT'), findsOneWidget);
      expect(watch.favorites, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('short watchlist keeps keyboard query and matching row usable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 440);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    TradeSymbol? selected;
    await tester.pumpWidget(
      MaterialApp(
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.8)),
              child: Preview34Markets(
                watch: watch,
                quotes: const {},
                refreshing: false,
                onRefresh: () {},
                onSelected: (symbol) => selected = symbol,
              ),
            ),
          ),
        ),
      ),
    );
    final query = find.byType(TextField);
    await tester.enterText(query, 'binance:btc');
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(query).controller;
    final row = find.byKey(const ValueKey('market-BTCUSDT'));
    expect(row.hitTestable(), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(query).controller, same(controller));
    expect(controller?.text, 'binance:btc');
    expect(row.hitTestable(), findsOneWidget);
    expect(tester.getRect(row).bottom, lessThan(160));
    expect(
      find.byKey(const Key('preview34-market-compact-controls')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(selected?.source, TradeSource.binance);
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(query).controller, same(controller));
    expect(row.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('preview34-market-compact-controls')),
      findsNothing,
    );
  });

  testWidgets(
    'flat selected action has no resting background and still presses',
    (tester) async {
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PreviewAction(
              key: const Key('flat-selection'),
              label: 'Chart',
              flatSelection: true,
              selected: true,
              showLabel: true,
              stacked: true,
              icon: Icons.show_chart,
              size: 48,
              onPressed: () => pressed++,
            ),
          ),
        ),
      );
      final action = find.byKey(const Key('flat-selection'));
      final box = find.descendant(
        of: action,
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration is BoxDecoration,
        ),
      );
      Color? background() =>
          (tester.widget<Container>(box).decoration as BoxDecoration).color;
      expect(background(), isNull);
      final gesture = await tester.startGesture(tester.getCenter(action));
      await tester.pump(const Duration(milliseconds: 110));
      expect(background(), isNotNull);
      await gesture.up();
      await tester.pump();
      expect(pressed, 1);
      expect(background(), isNull);
    },
  );
}
