import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_bar_replay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  testWidgets(
      'verified Bar Replay scopes VWAP to precisely the revealed prefix',
      (tester) async {
    final input = List.generate(
        12,
        (i) => PineChartCandle(
              TradeCandle(100 + i.toDouble(), 101 + i.toDouble(),
                  99 + i.toDouble(), 100 + i.toDouble(),
                  sourceVolume: i >= 7 ? 1000000 : 1),
              (i + (i >= 7 ? 1 : 0)) * 60000,
              (i + 1 + (i >= 7 ? 1 : 0)) * 60000,
            ));
    final replay = Preview34ClosedBarReplay(input);
    addTearDown(replay.dispose);
    Future<PineViewportGesturePane> at(int cutoff, bool verified) async {
      final raw = await replay.seek(cutoff);
      final frame =
          PineReplayPlaybackFrame.fromReply(cutoff, input.length, raw);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: PineWorkspaceChart.replay(
          playback: frame,
          supplied: input,
          navigationWitness: true,
          drawingWitness: true,
          fillAvailableSpace: true,
          verifiedTradedVolume: verified,
          tradedVolumeIntervalMs: 60000,
          fullWitnessLabel: 'Binance test fixture · 1m',
        ),
      )));
      await tester.pumpAndSettle();
      return tester.widget<PineViewportGesturePane>(
          find.byType(PineViewportGesturePane));
    }

    final early = await at(5, true);
    expect(early.anchoredVwapWitness, isTrue);
    expect(early.drawingShelfScope, isNull);
    expect(early.candles.length, 5);
    expect(early.revealedOpenUtcMs.last, 4 * 60000);
    expect(early.candles.last.sourceVolume, 1);
    const anchor = (openUtcMs: 120000, price: 950.0);
    const drawing = PineWitnessTrend(anchor, anchor,
        kind: PineWitnessDrawingKind.anchoredVwap);
    expect(
        PineAnchoredVwapFit.compute(
                drawing, early.revealedOpenUtcMs, early.candles,
                intervalMs: early.anchoredVwapIntervalMs)!
            .value,
        closeTo(103, 1e-12));
    final late = await at(10, true);
    expect(late.candles.last.sourceVolume, 1000000);
    final lateFit = PineAnchoredVwapFit.compute(
        drawing, late.revealedOpenUtcMs, late.candles,
        intervalMs: late.anchoredVwapIntervalMs)!;
    expect(lateFit.status, PineAnchoredVwapStatus.missingCandle);
    expect(lateFit.end, 6);
    expect(lateFit.value, closeTo(104, 1e-12),
        reason: 'no mass from poisoned post-gap candles can reach AVWAP');
    final rewoundInside = await at(5, true);
    final recovered = PineAnchoredVwapFit.compute(
        drawing, rewoundInside.revealedOpenUtcMs, rewoundInside.candles,
        intervalMs: rewoundInside.anchoredVwapIntervalMs)!;
    expect(recovered.status, PineAnchoredVwapStatus.complete);
    expect(recovered.value, closeTo(103, 1e-12));
    final rewind = await at(2, true);
    expect(
        PineAnchoredVwapFit.compute(
            drawing, rewind.revealedOpenUtcMs, rewind.candles),
        isNull);
    final unverified = await at(10, false);
    expect(unverified.anchoredVwapWitness, isFalse,
        reason: 'volume numbers alone are not traded-volume provenance');
  });
}
