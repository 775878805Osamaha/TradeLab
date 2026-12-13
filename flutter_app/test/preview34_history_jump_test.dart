import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_history_jump.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

void main() {
  final wall = DateTime.utc(2026, 12, 13, 13, 42);
  DateTime clock() => wall;
  testWidgets('UTC date chooser never submits invalid or open candles',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.pumpWidget(MaterialApp(home: Material(
      child: Builder(builder: (context) {
        return TextButton(
          child: const Text('Open history chooser'),
          onPressed: () async => selected = await showPreview34HistoryJump(
              context,
              interval: '5m',
              clock: clock),
        );
      }),
    )));
    await tester.tap(find.text('Open history chooser'));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('preview34-history-date-input'));
    final submit = find.byKey(const Key('preview34-history-date-submit'));
    await tester.enterText(input, '2026-02-30');
    await tester.pump();
    expect(tester.widget<PreviewRow>(submit).onTap, isNull);
    await tester.enterText(input, '2026-12-13 13:42');
    await tester.pump();
    expect(tester.widget<PreviewRow>(submit).onTap, isNull);
    await tester.enterText(input, '٢٠٢٦-١٢-١٣ ١٢:١٧');
    await tester.pump();
    expect(find.text('2026-12-13 12:15 UTC · 5m'), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(selected?.openUtcMs,
        DateTime.utc(2026, 12, 13, 12, 15).millisecondsSinceEpoch);
  });

  test('loaded matching closed prefix reuses exact rows, never later bars',
      () async {
    final target = Preview34HistoryTarget.parse('2026-12-13 12:17',
        interval: '5m', nowUtc: wall)!;
    final bars = List.generate(3, (i) {
      final time = target.openUtcMs - 300000 + i * 300000;
      return PineChartCandle(
        const TradeCandle(100, 103, 99, 102, sourceVolume: 8),
        time,
        time + 300000,
      );
    });
    final api = Preview34ClosedCandles(
      client: MockClient((_) async => throw StateError('unexpected HTTP')),
      clock: clock,
    );
    addTearDown(api.close);
    final result = await loadPreview34BinanceHistoryJump(
      const TradeSymbol(
          'BTCUSDT', 'Bitcoin', InstrumentKind.crypto, TradeSource.binance),
      '5m',
      api,
      target,
      clock: clock,
      current: PreviewFixture(
          'Verified source', 'BINANCE:BTCUSDT', '5', bars, const [], null),
    );
    expect(result.candles, hasLength(2));
    expect(result.candles.last, same(bars[1]));
    expect(result.candles.last.closeUtcMs, target.closeUtcMs);
    expect(result.script, isNull);
    expect(result.feeds, isEmpty);
  });
}
