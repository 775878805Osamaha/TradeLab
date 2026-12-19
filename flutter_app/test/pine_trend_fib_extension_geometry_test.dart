import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 60000, 120000, 360000, 420000, 480000];
  const a = (openUtcMs: 60000, price: 100.0);
  const b = (openUtcMs: 120000, price: 150.0);
  const c = (openUtcMs: 360000, price: 120.0);
  const plot = Size(220, 160);
  const view = ChartViewport(barWidth: 18, rightMarginBars: 1);
  const line = PineWitnessTrend(a, b,
      kind: PineWitnessDrawingKind.fibExtension, channelAnchor: c);

  test(
      'raw signed Fib prices, distinct defaults and exact revealed rail extent',
      () {
    expect(line.levels.ratios, [0, .618, 1, 1.618, 2, 2.618, 4.236]);
    expect(
        const PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.fibonacci)
            .levels
            .ratios
            .last,
        1.0);
    for (final scale in [
      const ChartPriceScale(40, 360, 160),
      const ChartPriceScale(40, 360, 160, logarithmic: true, inverted: true),
    ]) {
      final projection =
          PineWitnessDrawingProjection.project(line, times, view, scale, plot)!;
      final geometry = projection.fibExtension!;
      final expected = [120.0, 150.9, 170.0, 200.9, 220.0, 250.9, 331.8];
      expect(geometry.levels.length, expected.length);
      for (final (index, level) in geometry.levels.indexed) {
        expect(level.price, closeTo(expected[index], 1e-12));
      }
      final ratio = geometry.levels[3];
      expect(ratio.from.dy, closeTo(scale.y(200.9), 1e-12));
      expect(ratio.from.dx, projection.control!.dx);
      expect(
          ratio.to.dx,
          view.chartX(
              index: times.length - 1,
              plotWidth: plot.width,
              candleCount: times.length));
      expect(
          geometry.hit((ratio.from + ratio.to) / 2, guide: false, fill: false),
          isTrue);
      expect(geometry.hit(ratio.to.translate(16, 0), guide: false, fill: false),
          isFalse);
      expect(
          PineWitnessDrawingProjection.project(
              line, times.take(3).toList(), view, scale, plot),
          isNull);
      final down = PineWitnessTrend((
        openUtcMs: a.openUtcMs,
        price: b.price
      ), (
        openUtcMs: b.openUtcMs,
        price: a.price
      ), kind: line.kind, channelAnchor: c);
      expect(
          PineWitnessDrawingProjection.project(down, times, view, scale, plot)!
              .fibExtension!
              .levels[2]
              .price,
          70);
      expect(
          PineWitnessDrawingProjection.project(
                  down.copyWith(fibReverse: true), times, view, scale, plot)!
              .fibExtension!
              .levels[2]
              .price,
          170);
    }
  });

  test('custom mask, price label options and invalid log levels stay causal',
      () {
    const scale = ChartPriceScale(4, 360, 160, logarithmic: true);
    final configured = line.copyWith(
      levels: PineWitnessFibLevels([0, .618, 1.25, 1.618, 2, 2.618, 4.236],
          ['', '', 'هدف', '', '', '', '']),
      levelMask: 1 << 2,
      fibGuide: false,
      fibPrices: false,
    );
    final band = PineWitnessDrawingProjection.project(
            configured, times, view, scale, plot)!
        .fibExtension!
        .levels
        .single;
    expect(band.price, 182.5);
    expect(PineFibExtensionGeometry.label(band, prices: false), '125.0% · هدف');
    expect(PineFibExtensionGeometry.label(band, prices: true),
        '125.0% · 182.500 · هدف');
    final raw = PineDrawingShelfCodec.encode(
        (symbol: 'BTCUSDT', timeframe: '5m'), [configured], times);
    final restored = PineDrawingShelfCodec.decode(
            (symbol: 'BTCUSDT', timeframe: '5m'), raw, times)
        .single;
    expect(restored.levels.names, configured.levels.names);
    expect(restored.levelMask, configured.levelMask);
    expect(restored.fibGuide, isFalse);
    expect(restored.fibPrices, isFalse);
    expect(
        PineWitnessDrawingProjection.project(
                line.copyWith(fibReverse: true, levelMask: 1 << 6),
                times,
                view,
                scale,
                plot)!
            .fibExtension!
            .levels,
        isEmpty);
  });
}
