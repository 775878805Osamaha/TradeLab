import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Finder id(String value) => find.byKey(Key(value));

void main() {
  testWidgets('exact search can admit and save a pair while full catalog waits',
      (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await t.binding.setSurfaceSize(const Size(430, 910));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final pendingCatalog = Completer<List<TradeSymbol>>();
    final pendingProbe = Completer<TradeSymbol?>();
    const sol = TradeSymbol(
        'SOLUSDT', 'Solana / USDT', InstrumentKind.crypto, TradeSource.binance,
        spotCatalogAdmitted: true);
    final calls = <String>[];
    final sampled = DateTime.utc(2025, 12, 19, 20);
    await t.pumpWidget(MaterialApp(
      theme: preview34Theme(Brightness.dark),
      home: Preview34Shell(
        dark: true,
        onDark: (_) {},
        locale: const Locale('en'),
        onLocale: (_) {},
        marketRefreshEnabled: true,
        marketClock: () => sampled,
        spotCatalogLoader: () => pendingCatalog.future,
        exactSpotCatalogLoader: (ticker) {
          calls.add(ticker);
          return pendingProbe.future;
        },
        statsLoader: (ticker) async => PreviewMarketStat(
          ticker,
          60,
          1.25,
          sampled.millisecondsSinceEpoch,
        ),
      ),
    ));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = id(label);
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('preview34-tab-3');
    final input = find.descendant(
        of: id('preview34-markets-browse'), matching: find.byType(TextField));
    await t.enterText(input, 'CTRADER:SOLUSDT');
    await t.pump(const Duration(milliseconds: 500));
    expect(calls, isEmpty);
    await t.enterText(input, 'BINANCE:SOL/USDT');
    await t.pump(const Duration(milliseconds: 500));
    expect(calls, ['SOLUSDT']);
    expect(id('preview34-markets-exact-lookup'), findsOneWidget);
    pendingProbe.complete(sol);
    await t.pumpAndSettle();
    expect(id('preview34-markets-price-SOLUSDT'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await tap('preview34-markets-watchlists-SOLUSDT');
    await tap('preview34-markets-watchlist-edit-0');
    await tap('preview34-market-category-favorites');
    expect(id('preview34-markets-row-SOLUSDT'), findsOneWidget);
    pendingCatalog.complete([sol]);
    await t.pumpAndSettle();
    expect(id('preview34-markets-row-SOLUSDT'), findsOneWidget);
    expect(id('preview34-markets-row-BTCUSDT'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
