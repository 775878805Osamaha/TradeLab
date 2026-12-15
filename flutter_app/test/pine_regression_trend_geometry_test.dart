import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 60000, 180000, 240000, 300000, 600000];
  const plot = Size(240, 150);
  const view = ChartViewport(barWidth: 20);
  const a = (openUtcMs: 60000, price: 999.0);
  const b = (openUtcMs: 300000, price: 888.0);
  const trend = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.regression);
  final data = [900.0, 10.0, 13.0, 12.0, 17.0, 900.0]
      .map((close) => TradeCandle(100, 120, 90, close))
      .toList();

  test(
      'raw ordinal OLS and population residual deviation match independent math',
      () {
    final fit = PineRegressionTrendFit.compute(trend, times, data)!;
    expect(fit.samples, 4);
    expect(fit.slope, closeTo(2.0, 1e-12));
    expect(fit.priceAt(1), closeTo(10.0, 1e-12));
    expect(fit.priceAt(4), closeTo(16.0, 1e-12));
    expect(fit.sigma, closeTo(math.sqrt(1.5), 1e-12));
    final reversed = PineWitnessTrend(b, a, kind: trend.kind);
    expect(PineRegressionTrendFit.compute(reversed, times, data)!.slope,
        fit.slope);

    final open = trend.copyWith(regressionSource: PineRegressionSource.open);
    final flat = PineRegressionTrendFit.compute(open, times, data)!;
    expect(flat.priceAt(1), 100);
    expect(flat.sigma, 0);
    expect(
        PineRegressionTrendFit.compute(
            trend, times.take(4).toList(), data.take(4).toList()),
        isNull);
    expect(PineRegressionTrendFit.compute(trend, times, data.take(4).toList()),
        isNull);

    final suffix = [...data]..[5] = const TradeCandle(1, 2, 0, 1e15);
    expect(
        PineRegressionTrendFit.compute(trend, times, suffix)!.sigma, fit.sigma);
    final large =
        data.map((bar) => TradeCandle(100, 120, 90, 1e12 + bar.close)).toList();
    expect(
        PineRegressionTrendFit.compute(trend, times, large)!.slope, fit.slope);
    expect(
        PineRegressionTrendFit.compute(trend, times, large)!.sigma, fit.sigma);
  });

  test(
      'fit cache follows raw identity; bands clip and remain market-price based',
      () {
    const scale =
        ChartPriceScale(4, 30, 150, logarithmic: true, inverted: true);
    final original = PineWitnessDrawingLayout.build(
      [trend],
      times,
      view,
      scale,
      plot,
      rawCandles: data,
    );
    final projected = original.forDrawing(trend)!;
    final rail = projected.priceChannel!.sections.first;
    final x = rail.midline!.$1.dx;
    expect(scale.price(rail.midline!.$1.dy), closeTo(10, 1e-9));
    expect(
        scale.price(rail.base!.$1.dy), closeTo(10 - 2 * math.sqrt(1.5), 1e-9));
    expect(scale.price(rail.parallel!.$1.dy),
        closeTo(10 + 2 * math.sqrt(1.5), 1e-9));
    expect(rail.midline!.$1.dx, x);
    final zoom = PineWitnessDrawingLayout.build(
      [trend],
      times,
      const ChartViewport(barWidth: 23),
      scale,
      plot,
      rawCandles: data,
      previous: original,
    );
    expect(zoom.forDrawing(trend)!.regression, same(projected.regression));
    final revised = [...data]..[3] = const TradeCandle(100, 120, 90, 20);
    final updated = PineWitnessDrawingLayout.build(
      [trend],
      times,
      view,
      scale,
      plot,
      rawCandles: revised,
      previous: original,
    );
    expect(updated.forDrawing(trend)!.regression!.sigma,
        isNot(projected.regression!.sigma));
    final disabled = trend.copyWith(regressionUpper: 0, regressionLower: 0);
    final visible = PineWitnessDrawingProjection.project(
            disabled, times, view, scale, plot,
            rawCandles: data)!
        .priceChannel!;
    expect(
        visible.sections.every((section) =>
            section.band.isEmpty &&
            section.base == null &&
            section.parallel == null &&
            section.midline != null),
        isTrue);
  });
}
