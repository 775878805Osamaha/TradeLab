import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_picker.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_details.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const btc = TradeSymbol('BTCUSDT', 'BTC / USDT',
    InstrumentKind.crypto, TradeSource.binance, spotCatalogAdmitted: true,
    spotPriceDigits: 2, spotQuantityDigits: 5);
const pair = TradeSymbol('TESTUSDT', 'TEST / USDT',
    InstrumentKind.crypto, TradeSource.binance, spotCatalogAdmitted: true,
    spotPriceDigits: 7, spotQuantityDigits: 3);
const broker = TradeSymbol('TESTUSDT', 'Test counterparty',
    InstrumentKind.brokerMarket, TradeSource.ctrader);

Future<void> _search(WidgetTester t, String query) async {
  await t.enterText(find.byType(TextField), query);
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pumpAndSettle();
}

void main() {
  test('public discovery is authoritative, unique and bounded', () {
    expect(previewChartSpotCatalog([]).map((s) => s.code), ['BTCUSDT', 'ETHUSDT']);
    expect(previewChartSpotCatalog([pair]).single, same(pair));
    expect(previewChartSpotCatalog([pair, pair]), isEmpty);
    expect(previewChartSpotCatalog([pair, broker]), isEmpty);
    expect(previewChartSpotCatalog(const [
      TradeSymbol('TESTUSDT', 'unavailable', InstrumentKind.crypto, TradeSource.binance),
    ]), isEmpty);
    expect(previewChartSpotCatalog(List.generate(1201, (i) => TradeSymbol(
        'A${i}USDT', 'unused', InstrumentKind.crypto, TradeSource.binance,
        spotCatalogAdmitted: true))), isEmpty);
  });

  testWidgets('pending provider and cross-venue collisions cannot auto-select a ticker',
      (t) async {
    final delayed = Completer<List<TradeSymbol>>();
    TradeSymbol? selected;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
        TextButton(onPressed: () async {
          selected = await showPreviewSymbolPicker(context,
              spotCatalog: const [pair], brokerIndices: delayed.future,
              authoritativeBrokerCatalog: true);
        }, child: const Text('Open'))))));
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-pick-BTCUSDT')), findsNothing);
    await _search(t, 'test/usdt');
    expect(selected, isNull);
    delayed.complete(const [broker, btc]); // Spot identities cannot come from a broker.
    await t.pumpAndSettle();
    await _search(t, 'TESTUSDT');
    expect(selected, isNull);
    expect(find.byKey(const Key('preview34-pick-binance-TESTUSDT')), findsOneWidget);
    expect(find.byKey(const Key('preview34-pick-ctrader-TESTUSDT')), findsOneWidget);
    await _search(t, 'BINANCE:BTCUSDT');
    expect(selected, isNull);
    await _search(t, 'BINANCE:TEST/USDT');
    expect(selected, same(pair));
  });

  for (final ar in [false, true]) {
    testWidgets('UTC price-only witness and flat-range handling ar=$ar', (t) async {
      await t.binding.setSurfaceSize(const Size(360, 1100));
      addTearDown(() => t.binding.setSurfaceSize(null));
      Future<void> mount(TradeCandle candle) async {
        final open = DateTime.utc(2025, 12, 1, 16, 35).millisecondsSinceEpoch;
        await t.pumpWidget(MaterialApp(
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
          home: Preview34SymbolDetails(symbol: btc, interval: '5m',
              replay: false, syntheticDisplay: true,
              closed: PineChartCandle(candle, open, open + 300000)),
        ));
        await t.pumpAndSettle();
      }
      // Existing closed OHLC from pine_ha_readout_format_test.dart. Rechecked
      // against five 1m candles independently with exact decimal arithmetic.
      await mount(const TradeCandle(84795.38, 85407.36, 84692.0, 85393.1));
      final change = find.byKey(const Key('ep40-symbol-change'));
      final position = find.byKey(const Key('ep40-symbol-position'));
      expect(t.widget<Text>(change).data, '0.70%');
      expect(t.widget<Text>(position).data, '98.01%');
      await mount(const TradeCandle(20, 20, 20, 20));
      expect(t.widget<Text>(change).data, '0%');
      expect(position, findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('late chart reply cannot replace the selected raw candle ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final first = Completer<PreviewFixture>();
      final requests = <String>[];
      PreviewFixture sample(String code, double o, double c) =>
          PreviewFixture('Offline', 'BINANCE:$code', '5', [
            for (var i = 0; i < 24; i++)
              PineChartCandle(TradeCandle(o, o + 30, o - 10, c, sourceVolume: 1),
                  1735689600000 + i * 300000, 1735689600000 + (i + 1) * 300000),
          ], const [], null);
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
        home: Scaffold(body: Preview34ChartScreen(
          active: true, symbols: symbols,
          onImmersive: (_) {}, onAccount: () => fail('account access'),
          loadMarket: (symbol, _) async {
            requests.add(symbol.code);
            if (requests.length == 1) return first.future;
            return sample(symbol.code, 200, 195);
          },
        )),
      ));
      await t.pump();
      expect(requests, ['BTCUSDT']);
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      await t.pump();
      await t.pumpAndSettle();
      expect(requests, ['BTCUSDT', 'ETHUSDT']);
      first.complete(sample('BTCUSDT', 99, 110));
      await t.pumpAndSettle();
      Finder byId(String id) => find.byKey(Key(id));
      await t.tap(byId('preview34-chart-more'));
      await t.pumpAndSettle();
      final option = byId('preview34-symbol-details-option');
      await t.ensureVisible(option);
      await t.tap(option);
      await t.pumpAndSettle();
      String value(String key) => t.widget<Text>(byId(key)).data!;
      expect(value('preview34-symbol-details-identity'), 'ETHUSDT');
      expect(value('preview34-symbol-details-raw-close'), '195');
      final end = byId('ep40-symbol-position');
      if (end.evaluate().isEmpty) {
        await t.scrollUntilVisible(end, 150,
            scrollable: find.descendant(of: byId('preview34-symbol-details-route'),
                matching: find.byType(Scrollable)).last);
      }
      await t.ensureVisible(end);
      expect(value('ep40-symbol-change'), '-2.50%');
      expect(value('ep40-symbol-position'), '12.50%');
      expect(requests, hasLength(2));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('chart selects admitted public pairs and rejects retired rows ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final symbols = ValueNotifier<TradeSymbol?>(null);
      final catalog = ValueNotifier<List<TradeSymbol>>(const [btc, pair]);
      addTearDown(symbols.dispose);
      addTearDown(catalog.dispose);
      final loads = <TradeSymbol>[];
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light),
        home: Scaffold(body: ValueListenableBuilder<List<TradeSymbol>>(
          valueListenable: catalog,
          builder: (_, rows, child) => Preview34ChartScreen(
            active: true, symbols: symbols, spotCatalog: rows,
            onImmersive: (_) {}, onAccount: () => fail('unexpected broker request'),
            loadMarket: (symbol, _) async {
              loads.add(symbol);
              return PreviewFixture('Test', 'BINANCE:${symbol.code}', '5', [
                for (var i = 0; i < 24; i++)
                  PineChartCandle(const TradeCandle(100, 110, 90, 99, sourceVolume: 1),
                    1735689600000 + i * 300000, 1735689600000 + (i + 1) * 300000),
              ], const [], null);
            },
          ),
        )),
      ));
      await t.pumpAndSettle();
      Future<void> open() async {
        await t.tap(find.byKey(const Key('preview34-symbol')));
        await t.pumpAndSettle();
      }
      expect(loads.single.code, 'BTCUSDT');
      await open();
      catalog.value = const [btc];
      await t.pump();
      await _search(t, 'BINANCE:TEST/USDT');
      expect(loads, hasLength(1));
      expect(find.text(ar ? 'تغيّرت قائمة الأسواق. أعد البحث.' :
          'The market catalog changed. Search again.'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      catalog.value = const [btc, pair];
      await t.pump();
      await open();
      await _search(t, 'binance:test-usdt');
      expect(loads, hasLength(2));
      expect(loads.last, same(pair));
      expect(loads.last.spotPriceDigits, 7);
      await open();
      final row = find.byKey(const Key('preview34-pick-TESTUSDT'));
      expect(find.descendant(of: row,
          matching: find.byKey(const Key('preview34-symbol-current-marker'))), findsOneWidget);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(loads, hasLength(2), reason: 'Reselecting must keep the current chart');
      expect(t.takeException(), isNull);
    });
  }
}
