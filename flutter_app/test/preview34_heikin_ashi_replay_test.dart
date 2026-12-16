import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  testWidgets('HA draws and autoscales only revealed candles on a Replay rewind',
      (tester) async {
    const a = TradeCandle(10, 18, 9, 15, sourceVolume: 700);
    const b = TradeCandle(20, 35, 17, 30, sourceVolume: 800);
    const future = TradeCandle(500, 950, 200, 900, sourceVolume: 900);
    final source = [
      const PineChartCandle(a, 0, 60000),
      const PineChartCandle(b, 60000, 120000),
      const PineChartCandle(future, 120000, 180000),
    ];
    Future<PineViewportGesturePane> reveal(int count) async {
      final reply = <String,Object?>{
        'ok': true, 'cursor': count, 'length': source.length,
        'frame': <String,Object?>{
          'cursor': count, 'time_close': source[count-1].closeUtcMs,
        },
        'drawings': <String,Object?>{},
      };
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: PineWorkspaceChart.replay(
          supplied: source,
          playback: PineReplayPlaybackFrame.fromReply(count, source.length, reply),
          chartKind: ChartKind.heikinAshi,
          navigationWitness: true,
          fullWitnessLabel: 'FIXTURE',
        ),
      )));
      return tester.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane));
    }

    final full = await reveal(3);
    expect(full.displayScaleCandles!.last.high, 950);
    const toggle = ValueKey('pine-workspace-ha-toggle-ohlc');
    const market = ValueKey('pine-workspace-ha-market-ohlc');
    const derived = ValueKey('pine-workspace-ha-derived-ohlc');
    Finder price(Key row, String text) => find.descendant(
        of: find.byKey(row), matching: find.text(text));
    await tester.tap(find.byKey(toggle));
    await tester.pump();
    expect(price(market, 'C 900.0'), findsOneWidget);
    final rewind = await reveal(2);
    expect(price(market, 'C 900.0'), findsNothing);
    expect(price(market, 'C 30.0'), findsOneWidget);
    expect(price(derived, 'C 25.5'), findsOneWidget);
    await tester.tap(find.byKey(toggle));
    await tester.pump();
    expect(find.byKey(market), findsNothing);
    expect(rewind.candles, [a, b]);
    expect(rewind.displayScaleCandles, hasLength(2));
    final synthetic = rewind.displayScaleCandles!;
    expect((synthetic[0].open, synthetic[0].close), (12.5, 13.0));
    expect((synthetic[1].open, synthetic[1].high, synthetic[1].low,
        synthetic[1].close), (12.75, 35.0, 12.75, 25.5));
    expect(full.displayScaleCandles![1].close, synthetic[1].close);
    expect(rewind.witnessStyle!.chrome!.revealedVolumes, [700, 800]);
    final candlePainter = tester.widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter).whereType<PineWorkspaceCandlePainter>()
        .single;
    expect(candlePainter.candles, same(synthetic));
  });
}
