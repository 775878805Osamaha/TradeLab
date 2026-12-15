import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_symbol_picker.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

List<String> codes(String text, {InstrumentKind? category}) =>
    previewFindSymbols(text, category: category).map((s) => s.code).toList();

void main() {
  test('exact and prefix queries preserve catalog identities', () {
    expect(codes('  xau / usd '), ['XAUUSD']);
    expect(codes('btc').first, 'BTCUSDT');
    expect(codes(' US Dollar Gold '), ['XAUUSD']);
    expect(codes('الذهب'), ['XAUUSD']);
    expect(codes(''), tradeSymbols.map((s) => s.code).toList());
    expect(codes('...'), isEmpty);
  });

  test('venue-qualified search never reassigns the instrument', () {
    expect(codes('cTrader:XAU/USD'), ['XAUUSD']);
    expect(codes('BINANCE:BTCUSDT'), ['BTCUSDT']);
    expect(codes('BINANCE:XAUUSD'), isEmpty);
    expect(codes('unknown:XAUUSD'), isEmpty);
    expect(codes(':XAUUSD'), isEmpty);
    expect(codes('cTrader:xau:usd'), isEmpty);
    expect(codes('xauusd', category: InstrumentKind.crypto), isEmpty);
  });

  test('merges duplicate broker rows without hiding another venue', () {
    const duplicate = TradeSymbol(
      'xauusd',
      'Duplicate',
      InstrumentKind.gold,
      TradeSource.ctrader,
    );
    const other = TradeSymbol(
      'XAUUSD',
      'Other venue',
      InstrumentKind.crypto,
      TradeSource.binance,
    );
    final matches = previewFindSymbols('XAU/USD', extra: [duplicate, other]);
    expect(matches, hasLength(2));
    expect(matches.first, same(tradeSymbols.first));
    expect(matches.last, same(other));
    expect(previewFindSymbols('cTrader:XAUUSD', extra: [duplicate, other]), [
      tradeSymbols.first,
    ]);
  });

  Future<void> openPicker(
    WidgetTester tester,
    ValueChanged<TradeSymbol?> onSelected, {
    bool rtl = false,
    List<TradeSymbol>? broker,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: preview34Theme(rtl ? Brightness.dark : Brightness.light),
        builder: (context, child) => Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(rtl ? 1.8 : 1)),
            child: child!,
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                onSelected(await showPreviewSymbolPicker(
                  context,
                  brokerIndices: broker == null ? null : Future.value(broker),
                  authoritativeBrokerCatalog: broker != null,
                ));
              },
              child: const Text('Open picker'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
  }

  testWidgets('tapping the venue selects the same row in narrow RTL layout', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    TradeSymbol? selected;
    await openPicker(tester, (value) => selected = value, rtl: true);
    await tester.enterText(find.byType(TextField), 'XAU/USD');
    await tester.pumpAndSettle();
    // The trailing clear button used to take the editable slot's width.
    expect(tester.getSize(find.byType(EditableText)).width, greaterThan(100));
    expect(tester.getSize(find.byTooltip('Clear search')).width, 48);
    await tester.tap(find.text('cTrader'));
    await tester.pumpAndSettle();
    expect(selected?.code, 'XAUUSD');
    expect(selected?.source, TradeSource.ctrader);
    expect(find.text('Open picker'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard and result scrolling keep query controls visible', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 440);
    tester.view.viewInsets = const FakeViewPadding(bottom: 170);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await openPicker(tester, (_) {});
    final query = find.byType(EditableText);
    final list = find.byType(ListView);
    final initialQueryTop = tester.getTopLeft(query).dy;
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    await tester.drag(list, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );
    expect(tester.getTopLeft(query).dy, initialQueryTop);
    await tester.enterText(find.byType(TextField), 'xau');
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
    expect(find.text('XAUUSD').hitTestable(), findsOneWidget);
    expect(tester.getRect(list).bottom, lessThanOrEqualTo(270));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact picker keeps category and typed query independently', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 470);
    tester.view.viewInsets = const FakeViewPadding(bottom: 242);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    TradeSymbol? selected;
    await openPicker(tester, (value) => selected = value, rtl: true);
    final category = find.byKey(
      const ValueKey('preview34-search-compact-category'),
    );
    final field = find.byType(TextField);
    final gold = find.byKey(const ValueKey('preview34-pick-XAUUSD'));
    final goldTicker = find.descendant(of: gold, matching: find.text('XAUUSD'));
    await tester.enterText(field, 'cTrader:XAU/USD');
    await tester.pumpAndSettle();
    expect(goldTicker.hitTestable(), findsOneWidget);
    expect(tester.getSize(category).width, greaterThanOrEqualTo(44));
    Future<void> choose(String label) async {
      await tester.tap(category);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('preview34-search-option-$label')));
      await tester.pumpAndSettle();
    }

    await choose('crypto');
    expect(gold, findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'cTrader:XAU/USD');
    await tester.tap(category);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('preview34-panel-frame')),
        matching: find.byTooltip('Close'),
      ),
    );
    await tester.pumpAndSettle();
    expect(gold, findsNothing);
    await choose('all');
    expect(goldTicker.hitTestable(), findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(selected?.code, 'XAUUSD');
    expect(selected?.source, TradeSource.ctrader);
    expect(tester.takeException(), isNull);
  });

  testWidgets('IME search opens only a single nonblank match', (tester) async {
    TradeSymbol? selected;
    await openPicker(tester, (value) => selected = value);
    final field = find.byType(TextField);
    for (final value in ['', 'cTrader:', 'BINANCE:XAUUSD']) {
      await tester.enterText(field, value);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byType(Preview34SymbolPicker), findsOneWidget);
      expect(selected, isNull);
    }
    await tester.enterText(field, 'BINANCE:ETHUSDT');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(selected?.code, 'ETHUSDT');
    expect(selected?.source, TradeSource.binance);
  });

  testWidgets('IME prefers the literal verified code to suffix suggestions',
      (tester) async {
    const exact = TradeSymbol('EURUSD', 'Euro', InstrumentKind.brokerMarket, TradeSource.ctrader);
    const dotted = TradeSymbol('EUR.USD', 'Euro variant', InstrumentKind.brokerMarket, TradeSource.ctrader);
    const suffixed = TradeSymbol('EURUSDm', 'Euro mini', InstrumentKind.brokerMarket, TradeSource.ctrader);
    TradeSymbol? selected;
    await openPicker(tester, (value) => selected = value,
        broker: const [exact, dotted, suffixed]);
    final field = find.byType(TextField);
    await tester.enterText(field, 'cTrader:EUR/USD');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(selected, isNull, reason: 'two normalized broker codes are ambiguous');
    expect(find.byType(Preview34SymbolPicker), findsOneWidget);
    await tester.enterText(field, 'cTrader:EURUSD');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(selected?.code, exact.code);
    expect(selected?.source, TradeSource.ctrader);
    expect(find.byType(Preview34SymbolPicker), findsNothing);
  });

  testWidgets('hardware keyboard activates the focused result', (tester) async {
    TradeSymbol? selected;
    await openPicker(tester, (value) => selected = value);
    final title = find.text('XAUUSD');
    Focus.of(tester.element(title)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected?.code, 'XAUUSD');
  });
  testWidgets(
    'broker status distinguishes loading from failure without hiding search',
    (tester) async {
      final broker = Completer<List<TradeSymbol>>();
      await tester.pumpWidget(
        MaterialApp(home: Preview34SymbolPicker(brokerIndices: broker.future)),
      );
      expect(find.text('Loading broker symbols'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'XAU');
      await tester.pumpAndSettle();
      expect(find.text('XAUUSD').hitTestable(), findsOneWidget);
      broker.completeError(StateError('not available'));
      await tester.pumpAndSettle();
      expect(
        find.text('Broker catalog unavailable; local search is available'),
        findsOneWidget,
      );
      expect(find.text('XAUUSD').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
