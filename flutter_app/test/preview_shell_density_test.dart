import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/widgets/trade_shell_navigation.dart';

Finder by(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets('live quote sorting preserves the focused instrument identity', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    final now = DateTime.now().millisecondsSinceEpoch;
    final prices = ValueNotifier((bitcoin: 40000.0, ether: 1000.0));
    addTearDown(prices.dispose);
    final selected = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: prices,
          builder: (context, value, _) => Preview34Markets(
            watch: watch,
            quotes: {
              'BTCUSDT': PreviewMarketStat('BTCUSDT', value.bitcoin, 0, now),
              'ETHUSDT': PreviewMarketStat('ETHUSDT', value.ether, 0, now),
            },
            refreshing: false,
            onRefresh: () {},
            onSelected: (symbol) => selected.add(symbol.code),
          ),
        ),
      ),
    ));
    await tester.tap(by('preview34-market-column-price'));
    await tester.pumpAndSettle();
    final bitcoin = by('preview34-market-row-BTCUSDT');
    final ether = by('preview34-market-row-ETHUSDT');
    expect(
        tester.getTopLeft(bitcoin).dy, lessThan(tester.getTopLeft(ether).dy));
    final symbol = find.descendant(of: bitcoin, matching: find.text('BTCUSDT'));
    final focus = Focus.of(tester.element(symbol));
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue);
    prices.value = (bitcoin: 100.0, ether: 1000.0);
    await tester.pumpAndSettle();
    expect(
        tester.getTopLeft(ether).dy, lessThan(tester.getTopLeft(bitcoin).dy));
    expect(Focus.of(tester.element(symbol)), same(focus));
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, ['BTCUSDT']);
  });

  for (final locale in const [Locale('en'), Locale('ar')]) {
    final ar = locale.languageCode == 'ar';
    testWidgets('custom shell destinations align and remain tappable at large text ($locale)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(260, 590);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final selected = <int>[];
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.85),
            padding: const EdgeInsets.only(bottom: 22),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: Scaffold(
          bottomNavigationBar: TradeShellNavigation(
            selectedIndex: 0, onSelected: selected.add),
        ),
      ));
      await tester.pumpAndSettle();
      final boxes = [for (var i = 0; i < 4; i++)
        tester.getRect(by('trade-shell-tab-$i'))];
      expect(ar ? boxes.first.left : boxes.last.left,
          greaterThan(ar ? boxes.last.left : boxes.first.left));
      for (final box in boxes) {
        expect(box.top, boxes.first.top);
        expect(box.bottom, boxes.first.bottom);
        expect(box.height, greaterThanOrEqualTo(48));
        expect(box.bottom, closeTo(568, .01));
      }
      for (final box in boxes) {
        await tester.tapAt(Offset(box.center.dx, box.bottom - 2));
      }
      expect(selected, [0, 1, 2, 3]);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'compact quotes and independent favorites (${locale.languageCode})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      final selected = <String>[];
      final now = DateTime.now().millisecondsSinceEpoch;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
          home: Scaffold(
              body: Preview34Markets(
            watch: watch,
            quotes: {
              'BTCUSDT': PreviewMarketStat('BTCUSDT', 65432.10, .5, now)
            },
            refreshing: false,
            onRefresh: () {},
            onSelected: (symbol) => selected.add(symbol.code),
          )),
        ),
      );
      await tester.pumpAndSettle();
      final header = by('preview34-watchlist-header');
      final col = by('preview34-market-column-price');
      expect(header, findsOneWidget);
      expect(col, findsOneWidget);
      await tester.tap(by('preview34-market-sort'));
      await tester.pumpAndSettle();
      await tester.tap(by('preview34-market-layout-mode'));
      await tester.pumpAndSettle();
      expect(col, findsNothing);
      expect(by('preview34-compact-BTCUSDT'), findsOneWidget);
      final price = tester.getRect(by('preview34-price-BTCUSDT'));
      final change = tester.getRect(by('preview34-change-BTCUSDT'));
      expect(price.top, lessThan(change.top));
      expect(price.left, closeTo(change.left, .01));
      await tester.tap(by('preview34-favorite-BTCUSDT'));
      await tester.pumpAndSettle();
      expect(watch.isFavorite('BTCUSDT'), isTrue);
      expect(selected, isEmpty);
      final branch = find.descendant(
        of: by('preview34-market-open-BTCUSDT'),
        matching: find.text('BTCUSDT'),
      );
      Focus.of(tester.element(branch)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(selected, ['BTCUSDT']);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'short account and settings sheets fit without false actions (${locale.languageCode})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final changes = <bool>[];
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
        home: Scaffold(
            body: Preview34Settings(
          dark: ar,
          locale: locale,
          onDark: changes.add,
          onLocale: (_) {},
        )),
      ));
      await tester.tap(by('preview34-account'));
      await tester.pumpAndSettle();
      final frame = tester.getRect(by('preview34-panel-frame'));
      final lastRow = tester.getRect(by('preview34-ctrader-source'));
      expect(frame.bottom - lastRow.bottom, lessThan(5));
      expect(frame.height, lessThan(800 * .62));
      expect(find.text(ar ? 'غير متصل' : 'Disconnected'), findsOneWidget);
      expect(find.text(ar ? 'اتصال' : 'Connect'), findsNothing);
      await tester.tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      await tester.pumpAndSettle();
      await tester.tap(by('preview34-theme-choice'));
      await tester.pumpAndSettle();
      expect(tester.getSize(by('preview34-panel-frame')).height, lessThan(220));
      await tester.tap(by('preview34-theme-${!ar}'));
      await tester.pumpAndSettle();
      expect(changes, [!ar]);
      expect(tester.takeException(), isNull);
    });
  }
}
