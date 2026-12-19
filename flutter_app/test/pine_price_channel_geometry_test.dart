import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(220, 200);
  const view = ChartViewport(barWidth: 18, rightMarginBars: 1);
  const times = [0, 60000, 120000, 360000, 420000, 480000, 900000, 960000];
  const a = (openUtcMs: 120000, price: 110.0);
  const b = (openUtcMs: 420000, price: 160.0);
  const c = (openUtcMs: 360000, price: 170.0);
  const channel = PineWitnessTrend(a, b,
      kind: PineWitnessDrawingKind.priceChannel, channelAnchor: c);

  test('the same signed market-price offset holds under regular and log axes',
      () {
    for (final scale in [
      const ChartPriceScale(80, 250, 200),
      const ChartPriceScale(80, 250, 200, logarithmic: true, inverted: true),
    ]) {
      final geometry = PineWitnessDrawingProjection.project(
          channel, times, view, scale, plot)!;
      final shape = geometry.priceChannel!;
      expect(shape.priceOffset, 35,
          reason: 'offset uses ordinal A→B market slope');
      final section = shape.sections.first;
      expect(scale.price(section.base!.$1.dy), closeTo(110, 1e-9));
      expect(scale.price(section.parallel!.$1.dy), closeTo(145, 1e-9));
      final center = section.midline!.$1;
      expect(scale.price(center.dy), closeTo(127.5, 1e-9));
      expect(section.hit(center, fill: false), isTrue);
      if (scale.usesLogarithmic) {
        expect((section.base!.$1.dy + section.parallel!.$1.dy) / 2,
            isNot(closeTo(center.dy, .001)));
      }
      final below =
          channel.copyWith(channelAnchor: (openUtcMs: 360000, price: 107));
      expect(
          PineWitnessDrawingProjection.project(below, times, view, scale, plot)!
              .priceChannel!
              .priceOffset,
          closeTo(-28, 1e-9));
      expect(
          PineWitnessDrawingProjection.project(
              channel, [0, 60000, 120000, 420000], view, scale, plot),
          isNull);
      final zero =
          channel.copyWith(channelAnchor: (openUtcMs: 360000, price: 135));
      expect(
          PineWitnessDrawingProjection.project(zero, times, view, scale, plot),
          isNull);
    }
  });

  test('extensions stop at revealed tape and never draw a bogus log boundary',
      () {
    const scale = ChartPriceScale(100, 220, 200, logarithmic: true);
    final both = channel.copyWith(
      channelExtendLeft: true,
      channelExtendRight: true,
      channelMidline: false,
    );
    final shape =
        PineWitnessDrawingProjection.project(both, times, view, scale, plot)!
            .priceChannel!;
    expect(shape.sections.length, lessThanOrEqualTo(103));
    expect(shape.sections.first.base, isNull,
        reason: 'first raw prices are clipped');
    expect(shape.sections.first.band, isEmpty);
    expect(shape.sections.last.parallel, isNull);
    expect(shape.sections.last.midline, isNull);
    final finalRevealedX = view.chartX(
        index: times.length - 1,
        plotWidth: plot.width,
        candleCount: times.length);
    for (final section in shape.sections) {
      expect(section.band.every((point) => point.dx <= finalRevealedX + 1e-9),
          isTrue);
      for (final rail in [section.base, section.parallel, section.midline]) {
        if (rail == null) continue;
        expect(rail.$2.dx, lessThanOrEqualTo(finalRevealedX + 1e-9));
      }
    }
    expect(shape.visible, isTrue);
  });
}
