import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_price_text_formatter.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  test('derived display removes float noise without tick rounding or losing tiny values', () {
    String f(double value) => ChartPriceTextFormatter.syntheticPrice(value);
    expect(f(85071.95999999999), '85071.96');
    expect(f(84678.635), '84678.635');
    expect(f(.1 + .2), '0.3');
    expect(f(-0.0), '0.0');
    expect(f(1e-241), '1e-241');
    expect(double.parse(f(double.minPositive)), double.minPositive);
    expect(double.parse(f(double.maxFinite)), double.maxFinite);
    expect(f(double.infinity), '—');
    expect(f(double.nan), '—');
  });

  for (final ar in [false, true]) {
    testWidgets('HA header fits and announces separate closes ar=$ar', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 720);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      const market = TradeCandle(84795.38, 85407.36, 84692.0, 85393.1);
      const row = PineChartCandle(market, 1764606900000, 1764607200000);
      Future<void> mount(double scale) async {
        await t.pumpWidget(MaterialApp(
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(body: PineWorkspaceChart(
            navigationWitness: true, drawingWitness: true,
            fillAvailableSpace: true, lanes: [],
            historicalCandles: [row], chartKind: ChartKind.heikinAshi,
            fullWitnessLabel: 'BINANCE:BTCUSDT · 5m',
          )),
        ));
        await t.pumpAndSettle();
      }
      const pair = Key('pine-workspace-ha-close-pair');
      final raw = find.byKey(const Key('pine-workspace-ha-market-price'));
      final ha = find.byKey(const Key('pine-workspace-ha-derived-price'));
      final semantics = t.ensureSemantics();
      try {
        await mount(1.7);
        expect(t.getSize(find.byKey(pair)).height, 44);
        expect(t.widget<Text>(raw).data, '85393.1');
        expect(t.widget<Text>(ha).data, '85071.96');
        final rawCaption = find.text(ar ? 'إغلاق السوق' : 'Market close');
        final haCaption = find.text(ar ? 'HA محسوب' : 'HA synthetic');
        expect(t.getCenter(raw).dy, greaterThan(t.getCenter(rawCaption).dy));
        expect(t.getCenter(ha).dy, greaterThan(t.getCenter(haCaption).dy));
        expect(t.getSemantics(find.byKey(pair)).label,
          contains(ar ? 'إغلاق السوق:' : 'Market close:'));
        expect(t.getSemantics(find.byKey(pair)).label, contains('C 85071.96'));
        final pane = t.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane));
        expect(pane.candles.single, same(market));
        expect(pane.displayScaleCandles!.single.close,
          (market.open + market.high + market.low + market.close) / 4);
        expect(t.takeException(), isNull);

        t.view.physicalSize = const Size(390, 760);
        await mount(1);
        expect(t.getSize(find.byKey(pair)).height, 44);
        expect(t.widget<Text>(raw).data, '85393.1');
        expect(t.widget<Text>(ha).data, '85071.96');
        final toggle = find.byKey(const ValueKey('pine-workspace-ha-toggle-ohlc'));
        expect(t.getSize(toggle), const Size(44, 44));
        await t.tap(toggle);
        await t.pumpAndSettle();
        final marketOhlc = find.byKey(const ValueKey('pine-workspace-ha-market-ohlc'));
        final haOhlc = find.byKey(const ValueKey('pine-workspace-ha-derived-ohlc'));
        expect(find.descendant(of: marketOhlc, matching: find.text('O 84795.38')),
            findsOneWidget);
        expect(find.descendant(of: haOhlc, matching: find.text('C 85071.96')),
            findsOneWidget);
        await t.tap(toggle);
        await t.pumpAndSettle();
        expect(marketOhlc, findsNothing);
        expect(t.getSize(find.byKey(pair)).height, 44);
        expect(t.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }
}
