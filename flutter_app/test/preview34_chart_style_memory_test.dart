import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_series_renderer.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_style_memory.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const saved = (
  kind: ChartKind.baseline,
  input: ChartPriceInput.ohlc4,
  baselinePercent: 79
);

void main() {
  test(
      'appearance does not cross scopes or admit trade-derived modes or malformed state',
      () {
    var encoded = Preview34ChartStyles.saving(null, 'SOLUSDT', '5m', saved);
    expect(Preview34ChartStyles.decode(encoded)['SOLUSDT:5m'], saved);
    expect(Preview34ChartStyles.decode(encoded)['SOLUSDT:1m'], isNull);
    expect(Preview34ChartStyles.decode(encoded)['BTCUSDT:5m'], isNull);
    expect(
        () => Preview34ChartStyles.decode(
            encoded.replaceAll('"baseline"', '"range"')),
        throwsFormatException);
    expect(
        () => Preview34ChartStyles.decode(
            encoded.replaceAll('"version":1', '"version":1.0')),
        throwsFormatException);
    expect(
        () => Preview34ChartStyles.decode(encoded.replaceAll('":79', '":101')),
        throwsFormatException);
    for (var i = 0; i < 22; i++) {
      encoded = Preview34ChartStyles.saving(encoded, 'S${i}USDT', '5m', saved);
    }
    expect(Preview34ChartStyles.decode(encoded).length,
        Preview34ChartStyles.limit);
    expect(Preview34ChartStyles.decode(encoded).containsKey('SOLUSDT:5m'),
        isFalse);
  });

  testWidgets(
      'a mounted chart can save and restore its price presentation after recreation',
      (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    t.view.physicalSize = const Size(430, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    Future<void> host() async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Preview34ChartScreen(
        active: true,
        symbols: symbols,
        onAccount: () {},
        onImmersive: (_) {},
        loadMarket: (symbol, _) async => PreviewFixture(
            'Test fixture',
            'BINANCE:${symbol.code}',
            '5',
            [
              for (var i = 0; i < 40; i++)
                PineChartCandle(
                    TradeCandle(9.9 + i, 10.2 + i, 9.8 + i, 10.0 + i),
                    1700000000000 + i * 300000,
                    1700000000000 + (i + 1) * 300000)
            ],
            const [],
            null),
      ))));
      await t.pumpAndSettle();
    }

    Future<void> tap(String key) async {
      final finder = find.byKey(Key(key));
      await t.ensureVisible(finder);
      await t.pumpAndSettle();
      expect(finder.hitTestable(), findsOneWidget);
      await t.tap(finder);
      await t.pumpAndSettle();
    }

    ChartKind kind() =>
        t.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart)).chartKind;
    await host();
    await tap('preview34-chart-appearance');
    await tap('preview34-chart-type-row');
    await tap('preview34-type-area');
    expect(kind(), ChartKind.area);
    await tap('preview34-chart-appearance');
    await tap('preview34-chart-save-style');
    const store = Preview34ChartStyleStore();
    final persisted = await t.runAsync(() => store.read('BTCUSDT', '5m'));
    expect(persisted?.kind, ChartKind.area);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await host();
    expect(kind(), ChartKind.candles);
    await tap('preview34-chart-appearance');
    await tap('preview34-chart-restore-style');
    expect(kind(), ChartKind.area);
  });
}
