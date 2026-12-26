import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 60000, 120000, 360000, 420000, 480000];
  const a = (openUtcMs: 60000, price: 999.0);
  const line =
      PineWitnessTrend(a, a, kind: PineWitnessDrawingKind.anchoredVwap);
  const rows = [
    TradeCandle(980, 1200, 900, 1000, sourceVolume: 500),
    TradeCandle(9, 13, 8, 12, sourceVolume: 2),
    TradeCandle(17, 20, 14, 20, sourceVolume: 3),
    TradeCandle(99, 109, 89, 100, sourceVolume: 0),
    TradeCandle(12, 13, 11, 12),
    TradeCandle(38, 40, 36, 38, sourceVolume: 800),
  ];
  const plot = Size(230, 180);
  const view = ChartViewport(barWidth: 20);
  test(
      'raw independent weighted oracle, zero-volume bar and terminal volume gap',
      () {
    final fit = PineAnchoredVwapFit.compute(line, times, rows)!;
    // HLC3 = 11 and 18; (11×2 + 18×3) / (2+3) = 15.2.
    expect(fit.anchor, 1);
    expect(fit.anchorPrice, closeTo(11, 1e-12));
    expect(fit.prices,
        [closeTo(11, 1e-12), closeTo(15.2, 1e-12), closeTo(15.2, 1e-12)]);
    expect(fit.end, 3);
    expect(fit.status, PineAnchoredVwapStatus.missingVolume);
    expect(fit.value, closeTo(15.2, 1e-12));
    final close =
        line.copyWith(anchoredVwapSource: PineAnchoredVwapSource.close);
    expect(PineAnchoredVwapFit.compute(close, times, rows)!.value,
        closeTo(16.8, 1e-12));
    final previous = PineAnchoredVwapFit.compute(
        line, times.take(3).toList(), rows.take(3).toList())!;
    expect(previous.value, fit.value);
    expect(
        PineAnchoredVwapFit.compute(
            line, times.take(1).toList(), rows.take(1).toList()),
        isNull);
    expect(PineAnchoredVwapFit.compute(line, times, rows.take(4).toList()),
        isNull);
    final early = line.copyWith(
        first: (openUtcMs: 360000, price: 1),
        last: (openUtcMs: 360000, price: 1));
    expect(
        PineAnchoredVwapFit.compute(
                early, times.take(4).toList(), rows.take(4).toList())!
            .status,
        PineAnchoredVwapStatus.noTrades);
    final long =
        List.generate(PineAnchoredVwapFit.maxSamples + 1, (i) => i * 60000);
    final capped = PineAnchoredVwapFit.compute(
        line.copyWith(
            first: (openUtcMs: 0, price: 1), last: (openUtcMs: 0, price: 1)),
        long,
        List.filled(long.length, rows[1]))!;
    expect(capped.status, PineAnchoredVwapStatus.limit);
    expect(capped.prices, isEmpty);
  });

  test('UTC gap halts VWAP without consuming the post-gap Replay candle', () {
    final contiguousTimes = times.take(3).toList();
    final prefixRows = rows.take(3).toList();
    final rewound = PineAnchoredVwapFit.compute(
      line,
      contiguousTimes,
      prefixRows,
      intervalMs: 60000,
    )!;
    expect(rewound.status, PineAnchoredVwapStatus.complete);
    expect(rewound.value, closeTo(15.2, 1e-12));
    final advanced = PineAnchoredVwapFit.compute(
      line,
      times,
      rows,
      intervalMs: 60000,
    )!;
    expect(advanced.status, PineAnchoredVwapStatus.missingCandle);
    expect(advanced.prices, rewound.prices);
    expect(advanced.end, rewound.end);
    final afterGap = line.copyWith(
      first: (openUtcMs: 360000, price: 1),
      last: (openUtcMs: 360000, price: 1),
    );
    final restarted = PineAnchoredVwapFit.compute(
      afterGap,
      times,
      rows,
      intervalMs: 60000,
    )!;
    expect(restarted.status, PineAnchoredVwapStatus.missingVolume);
    expect(restarted.prices, [
      null,
    ], reason: 'Known zero volume is not missing');
    expect(
      PineAnchoredVwapFit.compute(line, times, rows, intervalMs: 0),
      isNull,
    );
  });

  test(
    'cached projections are recomputed when the attested interval changes',
    () {
      const scale = ChartPriceScale(5, 45, 180);
      final compatible = PineWitnessDrawingLayout.build(
        [line],
        times,
        view,
        scale,
        plot,
        rawCandles: rows,
        allowVwap: true,
      );
      final qualified = PineWitnessDrawingLayout.build(
        [line],
        times,
        view,
        scale,
        plot,
        rawCandles: rows,
        allowVwap: true,
        vwapIntervalMs: 60000,
        previous: compatible,
      );
      final fit = qualified.anchoredVwapFor(line)!;
      expect(fit.status, PineAnchoredVwapStatus.missingCandle);
      expect(qualified.forDrawing(line)!.anchoredVwap!.paths.single.length, 2);
      expect(fit, isNot(same(compatible.anchoredVwapFor(line))));
    },
  );

  test('projection and hit use the same visible, transformed prefix', () {
    for (final scale in [
      const ChartPriceScale(5, 45, 180),
      const ChartPriceScale(5, 45, 180, logarithmic: true, inverted: true),
    ]) {
      final projection = PineWitnessDrawingProjection.project(
          line, times, view, scale, plot,
          rawCandles: rows)!;
      final curve = projection.anchoredVwap!;
      expect(curve.paths.single.length, 3);
      expect(curve.endPoint!.dy, closeTo(scale.y(15.2), 1e-8));
      expect(
          curve.endPoint!.dx,
          view.chartX(
              index: 3, plotWidth: plot.width, candleCount: times.length));
      expect(curve.hit(curve.endPoint!), isTrue);
      expect(curve.hit(curve.endPoint!.translate(19, 0)), isFalse);
    }
    const scale = ChartPriceScale(5, 45, 180);
    final withoutProvenance = PineWitnessDrawingLayout.build(
        [line], times, view, scale, plot,
        rawCandles: rows);
    expect(withoutProvenance.forDrawing(line), isNull);
    final raw = PineWitnessDrawingLayout.build([line], times, view, scale, plot,
        rawCandles: rows, allowVwap: true);
    expect(raw.forDrawing(line)!.vwapFit!.value, closeTo(15.2, 1e-12));
    final zoom = PineWitnessDrawingLayout.build(
        [line], times, const ChartViewport(barWidth: 26), scale, plot,
        rawCandles: rows, allowVwap: true, previous: raw);
    expect(zoom.forDrawing(line)!.vwapFit, same(raw.forDrawing(line)!.vwapFit));
  });
}
