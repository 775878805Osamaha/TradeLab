import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_picker.dart';

const index = TradeSymbol(
    'INDTEST', 'Test index', InstrumentKind.equityIndex, TradeSource.ctrader);
const indexFilter = ValueKey('market-filter-equityIndex');
const indexRow = ValueKey('preview34-pick-INDTEST');

Widget picker(Future<List<TradeSymbol>> source) => MaterialApp(
      home: Preview34SymbolPicker(brokerIndices: source),
    );

void main() {
  testWidgets('loaded indices can be filtered on normal search layout',
      (tester) async {
    final catalog = Completer<List<TradeSymbol>>();
    await tester.pumpWidget(picker(catalog.future));
    expect(find.byKey(indexFilter), findsNothing);
    catalog.complete([index]);
    await tester.pumpAndSettle();
    final filter = find.byKey(indexFilter);
    expect(filter, findsOneWidget);
    await tester.ensureVisible(filter);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(find.byKey(indexRow), findsOneWidget);
    expect(find.byKey(const ValueKey('preview34-pick-XAUUSD')), findsNothing);
  });

  testWidgets(
      'owner catalog displays only verified broker codes without guessing the asset class',
      (tester) async {
    const metalCode = TradeSymbol(
      'SILVER.demo',
      'SILVER.demo',
      InstrumentKind.brokerMarket,
      TradeSource.ctrader,
    );
    final catalog = Completer<List<TradeSymbol>>();
    await tester.pumpWidget(MaterialApp(
      home: Preview34SymbolPicker(
        brokerIndices: catalog.future,
        authoritativeBrokerCatalog: true,
      ),
    ));
    const local = ValueKey('preview34-pick-XAUUSD');
    expect(find.byKey(local), findsNothing);
    catalog.complete([metalCode]);
    await tester.pumpAndSettle();
    expect(find.byKey(local), findsNothing);
    final filter = find.byKey(const ValueKey('market-filter-brokerMarket'));
    expect(filter, findsOneWidget);
    await tester.ensureVisible(filter);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview34-pick-SILVER.demo')),
        findsOneWidget);
    expect(find.byKey(indexFilter), findsNothing);
    expect(
        previewFindSymbols('cTrader:silver.demo',
            extra: [metalCode], showLocalBroker: false),
        [metalCode]);
  });

  testWidgets('owner catalog matches the broker classification, not the code',
      (tester) async {
    const actual = TradeSymbol(
      'A17.test',
      'A17.test',
      InstrumentKind.brokerMarket,
      TradeSource.ctrader,
      brokerCategory: 'Energy contracts',
      brokerAssetClass: 'Commodities',
    );
    const unknown = TradeSymbol(
      'OIL.maybe',
      'OIL.maybe',
      InstrumentKind.brokerMarket,
      TradeSource.ctrader,
    );
    await tester.pumpWidget(MaterialApp(home: Preview34SymbolPicker(
      brokerIndices: Future.value([actual, unknown]),
      authoritativeBrokerCatalog: true,
    )));
    await tester.pumpAndSettle();
    expect(find.text('Commodities · Energy contracts'), findsOneWidget);
    expect(
      previewFindSymbols('cTrader:energy commodities',
          extra: [actual, unknown], showLocalBroker: false),
      [actual],
    );
    expect(
      previewFindSymbols('cTrader:metals',
          extra: [actual, unknown], showLocalBroker: false),
      isEmpty,
    );
  });

  testWidgets('broker discovery failure leaves built-in symbols available',
      (tester) async {
    final catalog = Completer<List<TradeSymbol>>();
    await tester.pumpWidget(picker(catalog.future));
    catalog.completeError(StateError('unavailable'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(indexFilter), findsNothing);
    expect(find.byKey(const ValueKey('preview34-pick-XAUUSD')), findsOneWidget);
  });

  testWidgets('retired broker discovery cannot repopulate the catalog',
      (tester) async {
    final retired = Completer<List<TradeSymbol>>();
    final current = Completer<List<TradeSymbol>>();
    await tester.pumpWidget(picker(retired.future));
    await tester.pumpWidget(picker(current.future));
    current.complete(const []);
    retired.complete([index]);
    await tester.pumpAndSettle();
    expect(find.byKey(indexFilter), findsNothing);
    expect(find.byKey(indexRow), findsNothing);
  });
}
