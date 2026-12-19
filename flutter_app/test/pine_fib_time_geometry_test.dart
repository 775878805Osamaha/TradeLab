import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 10, 50, 60, 90, 100, 160, 170];
  const viewport = ChartViewport(barWidth: 12, rightMarginBars: 6);
  const scale = ChartPriceScale(10, 100, 120);
  const plot = Size(240, 120);
  const a = (openUtcMs: 10, price: 50.0);
  const b = (openUtcMs: 60, price: 50.0);
  const c = (openUtcMs: 100, price: 65.0);

  test('time zone indexes use actual revealed bars across timestamp gaps', () {
    const draw =
        PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.fibTimeZone);
    final marks = PineWitnessDrawingProjection.project(
            draw, times, viewport, scale, plot)!
        .fibTime!
        .marks;
    expect(marks.take(4).map((m) => m.index), [1, 3, 5, 7]);
    expect(marks.take(4).every((m) => !m.outsideTape), isTrue);
    expect(
        marks[2].x,
        viewport.chartX(
            index: 5, candleCount: times.length, plotWidth: plot.width));
    expect(marks.where((m) => m.outsideTape).first.index, 11);
    // Identical timeframe-local anchor time can reproject after a pan, not retarget.
    final pan = PineWitnessDrawingProjection.project(
            draw,
            times,
            const ChartViewport(
                barWidth: 12, rightMarginBars: 6, scrollBars: 2),
            scale,
            plot)!
        .fibTime!
        .marks;
    expect(pan.first.index, marks.first.index);
    expect(pan.first.x - marks.first.x, 24);
    expect(
        PineWitnessDrawingProjection.project(
            draw,
            times.where((t) => t != b.openUtcMs).toList(),
            viewport,
            scale,
            plot),
        isNull);
  });

  test('trend time uses independent basis, signed projection, causal restore',
      () {
    const draw = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.trendFibTime, channelAnchor: c);
    final full = PineWitnessDrawingProjection.project(
            draw, times, viewport, scale, plot)!
        .fibTime!;
    expect(full.marks.where((m) => m.ratio == .618).single.index,
        closeTo(6.236, 1e-10));
    expect(full.marks.where((m) => m.ratio == 1).single.index, 7);
    final future = full.marks.where((m) => m.ratio == 1.382).single;
    expect(future.index, closeTo(7.764, 1e-10));
    expect(future.outsideTape, isTrue);
    expect(PineFibTimeGeometry.label(future, arabic: false),
        'Time projection · 1.382');
    expect(full.hit(Offset(future.x, 20), guide: false, fill: true), isTrue);
    // A projected column can be selected, but never fills an unrevealed
    // span. Widen the geometry so the test point is outside both hit slops.
    final wide = PineFibTimeGeometry.project(
      draw.copyWith(
          levels: PineWitnessFibLevels(
              [0, 1, 3, 5, 8, 13, 21], List.filled(7, ''),
              timeAxis: true)),
      const Offset(0, 60),
      const Offset(100, 60),
      times,
      const ChartViewport(barWidth: 20, rightMarginBars: 10),
      const Size(380, 120),
    )!;
    final firstProjected = wide.marks.firstWhere((mark) => mark.outsideTape);
    final lastObserved = wide.marks.lastWhere((mark) => !mark.outsideTape);
    expect(
        wide.hit(Offset((firstProjected.x + lastObserved.x) / 2, 20),
            guide: false, fill: true),
        isFalse);
    final reverse = PineWitnessDrawingProjection.project(
            draw.copyWith(fibReverse: true), times, viewport, scale, plot)!
        .fibTime!
        .marks;
    expect(reverse.where((m) => m.ratio == 1.618).single.index,
        closeTo(1.764, 1e-10));
    expect(
        PineWitnessDrawingProjection.project(
            draw, times.take(5).toList(), viewport, scale, plot),
        isNull);
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    final store = PineDrawingShelfCodec.encode(scope, [draw], times);
    expect(
        () =>
            PineDrawingShelfCodec.decode(scope, store, times.take(5).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    expect(
        () => PineDrawingShelfCodec.decode(
            (symbol: 'BTCUSDT', timeframe: '1m'), store, times),
        throwsFormatException);
  });
}
