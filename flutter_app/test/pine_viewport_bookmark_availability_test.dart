import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  testWidgets(
      'Preview exposes saved chart views only for qualified closed charts',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    const candle = TradeCandle(110, 120, 100, 115);
    Future<void> mount(
        {required bool qualified, required bool confirmed}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: PineWorkspaceChart(
        lanes: const [],
        fullWitnessLabel: 'BINANCE:BTCUSDT · 5m',
        historicalCandles: [
          PineChartCandle(candle, 1710000000000, 1710000300000,
              confirmed: confirmed),
        ],
        fillAvailableSpace: true,
        navigationWitness: true,
        drawingWitness: true,
        drawingShelfScope:
            qualified ? (symbol: 'BTCUSDT', timeframe: '5m') : null,
      ))));
      await tester.pumpAndSettle();
    }

    final view = find.byTooltip('Saved chart view');
    await mount(qualified: true, confirmed: true);
    expect(view, findsOneWidget);
    await mount(qualified: false, confirmed: true);
    expect(view, findsNothing);
    await mount(qualified: true, confirmed: false);
    expect(view, findsNothing);
  });
}
