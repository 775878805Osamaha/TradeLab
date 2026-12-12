import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  for (final (label, slide, verified, modifiedOverlap, gap, follow) in [
    ('append', false, true, false, false, false),
    ('rolling window', true, true, false, false, false),
    ('follow newest close', true, true, false, false, true),
    ('Replay/unqualified mode', true, false, false, false, false),
    ('changed historical candle', true, true, true, false, false),
    ('unverified gap', true, true, false, true, false),
  ]) {
    testWidgets('Live viewport: $label', (tester) async {
      final previous = [
        for (var i = 0; i < 32; i++)
          TradeCandle(100 + i * .01, 105 + i * .01, 95, 102),
      ];
      final opens = [for (var i = 0; i < previous.length; i++) i * 60000];
      final initial = ChartViewport(
          barWidth: 12, scrollBars: follow ? 0 : 8, rightMarginBars: 2);
      late ChartViewport latest;
      late double width;

      Widget host(List<TradeCandle> bars, List<int> times) => MaterialApp(
            home: SizedBox(
              width: 400,
              height: 400,
              child: PineViewportGesturePane(
                candles: bars,
                revealedOpenUtcMs: times,
                seriesIdentity: 'BINANCE:BTCUSDT · 1m',
                initialViewport: initial,
                confirmedLiveIntervalMs: verified ? 60000 : null,
                plot: (viewport, scale, plotSize) {
                  latest = viewport;
                  width = plotSize.width;
                  return const SizedBox.expand();
                },
              ),
            ),
          );

      await tester.pumpWidget(host(previous, opens));
      final oldIndex = follow ? previous.length - 1 : 21;
      final before = latest.chartX(
          index: oldIndex, candleCount: previous.length, plotWidth: width);
      final next = [
        ...previous.skip(slide ? 1 : 0),
        const TradeCandle(103, 109, 92, 103),
      ];
      if (modifiedOverlap) {
        next[4] = const TradeCandle(101, 110, 90, 103);
      }
      final nextOpens = [
        ...opens.skip(slide ? 1 : 0),
        opens.last + (gap ? 120000 : 60000),
      ];
      await tester.pumpWidget(host(next, nextOpens));
      if (follow) {
        expect(latest, initial);
        expect(
            latest.chartX(
                index: next.length - 1,
                candleCount: next.length,
                plotWidth: width),
            closeTo(before, 1e-12));
      } else if (verified && !modifiedOverlap && !gap) {
        expect(latest.scrollBars, initial.scrollBars + 1);
        expect(latest.barWidth, initial.barWidth);
        expect(
            latest.chartX(
                index: oldIndex - (slide ? 1 : 0),
                candleCount: next.length,
                plotWidth: width),
            closeTo(before, 1e-12));
      } else {
        expect(latest, initial);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
