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
                drawingWitness: true,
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
      final crosshair = find.byKey(const ValueKey('pine-witness-crosshair'));
      final topLeft = tester.getTopLeft(crosshair);
      await tester.tapAt(topLeft + Offset(before, 140));
      await tester.pump(const Duration(milliseconds: 400));

      ({int index, double price})? inspection() {
        final dynamic painter = tester.widget<CustomPaint>(crosshair).painter;
        return painter.inspection.value as ({int index, double price})?;
      }

      final inspected = inspection();
      expect(inspected?.index, oldIndex);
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
      if (verified && !modifiedOverlap && !gap) {
        expect(inspection(),
            (index: oldIndex - (slide ? 1 : 0), price: inspected!.price));
      } else {
        expect(inspection(), isNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final mode in ['historical center', 'inspected candle', 'live edge']) {
    testWidgets('Preview resize preserves the $mode', (tester) async {
      final candles = List<TradeCandle>.filled(
        160, const TradeCandle(100, 105, 95, 102),
      );
      final opens = [for (var i = 0; i < candles.length; i++) i * 60000];
      final initial = ChartViewport(
        barWidth: 12, scrollBars: mode == 'live edge' ? 0 : 32,
        rightMarginBars: 2,
      );
      late ChartViewport current;
      late double plotWidth;
      Widget host(double width, {String series = 'BTCUSDT'}) => MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: 400,
            child: PineViewportGesturePane(
              candles: candles,
              revealedOpenUtcMs: opens,
              drawingWitness: true,
              seriesIdentity: series,
              initialViewport: initial,
              witnessStyle: const PineViewportWitnessStyle(
                reserveCompactLegend: true,
              ),
              plot: (viewport, scale, size) {
                current = viewport;
                plotWidth = size.width;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      double x(int index) => current.chartX(
        index: index, candleCount: candles.length, plotWidth: plotWidth,
      );
      final crosshair = find.byKey(const ValueKey('pine-witness-crosshair'));
      ({int index, double price})? inspection() {
        final dynamic painter = tester.widget<CustomPaint>(crosshair).painter;
        return painter.inspection.value as ({int index, double price})?;
      }

      // At this width, index 115 is exactly at the center of the scrolled
      // view. Index 121 is an intentionally off-center inspection.
      await tester.pumpWidget(host(412));
      final index = mode == 'inspected candle' ? 121 : 115;
      final proportion = x(index) / plotWidth;
      if (mode == 'inspected candle') {
        await tester.tapAt(tester.getTopLeft(crosshair) + Offset(x(index), 140));
        await tester.pump(const Duration(milliseconds: 400));
        expect(inspection()?.index, index);
      }
      final before = inspection();

      await tester.pumpWidget(host(340));
      expect(current.barWidth, initial.barWidth);
      if (mode == 'live edge') {
        expect(current, initial);
      } else {
        expect(x(index) / plotWidth, closeTo(proportion, 1e-12));
      }
      expect(inspection(), before);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(host(412));
      expect(current, initial);
      expect(inspection(), before);

      if (mode == 'inspected candle') {
        // An old series cannot supply a resize anchor to the new series,
        // even when the supplied candle objects happen to be identical.
        await tester.pumpWidget(host(340, series: 'ETHUSDT'));
        expect(current, initial);
        expect(inspection(), isNull);
      }
    });
  }

  testWidgets('verified historical prepend keeps the inspected candle and x',
      (tester) async {
    const candle = TradeCandle(100, 105, 95, 102);
    const style = PineViewportWitnessStyle(reserveCompactLegend: true);
    const viewport =
        ChartViewport(barWidth: 12, scrollBars: 20, rightMarginBars: 2);
    final previous = List<TradeCandle>.filled(64, candle);
    final opens = [for (var i = 0; i < 64; i++) (i + 8) * 60000];
    late ChartViewport latest;
    late double width;
    Widget host(List<TradeCandle> bars, List<int> times) => MaterialApp(
          home: PineViewportGesturePane(
            candles: bars,
            revealedOpenUtcMs: times,
            seriesIdentity: 'BINANCE:BTCUSDT · 1m',
            initialViewport: viewport,
            witnessStyle: style,
            drawingWitness: true,
            onRequestOlderHistory: () {},
            plot: (view, scale, size) {
              latest = view;
              width = size.width;
              return const SizedBox.expand();
            },
          ),
        );
    final crosshair = find.byKey(const ValueKey('pine-witness-crosshair'));
    ({int index, double price})? inspection() {
      final dynamic painter = tester.widget<CustomPaint>(crosshair).painter;
      return painter.inspection.value as ({int index, double price})?;
    }

    await tester.pumpWidget(host(previous, opens));
    const oldIndex = 30;
    final x = latest.chartX(
        index: oldIndex, candleCount: previous.length, plotWidth: width);
    await tester.tapAt(tester.getTopLeft(crosshair) + Offset(x, 140));
    await tester.pump(const Duration(milliseconds: 400));
    final inspected = inspection();
    expect(inspected?.index, oldIndex);

    final next = [...List<TradeCandle>.filled(8, candle), ...previous.take(56)];
    final nextOpens = [for (var i = 0; i < 64; i++) i * 60000];
    await tester.pumpWidget(host(next, nextOpens));

    expect(inspection(), (index: oldIndex + 8, price: inspected!.price));
    expect(
        latest.chartX(
            index: oldIndex + 8, candleCount: next.length, plotWidth: width),
        closeTo(x, 1e-12));
    expect(tester.takeException(), isNull);
  });
}
