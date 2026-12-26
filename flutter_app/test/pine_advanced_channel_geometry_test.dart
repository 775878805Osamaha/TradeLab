import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const a = (openUtcMs: 1000, price: 100.0);
  const b = (openUtcMs: 3000, price: 120.0);
  const c = (openUtcMs: 2000, price: 150.0);
  const plot = Size(140, 200);
  const times = [0, 1000, 2000, 3000, 4000];
  const viewport = ChartViewport(barWidth: 14, rightMarginBars: 2);
  const scales = [
    ChartPriceScale(75, 225, 200),
    ChartPriceScale(75, 225, 200, logarithmic: true, inverted: true),
  ];

  test(
      'disjoint time windows preserve signed raw parallel slopes and overlap only',
      () {
    for (final scale in scales) {
      const drawing = PineWitnessTrend(a, b,
          kind: PineWitnessDrawingKind.disjointChannel, channelAnchor: c);
      final geometry = PinePriceChannelGeometry.project(
        drawing,
        Offset(20, scale.y(100)),
        Offset(80, scale.y(120)),
        Offset(50, scale.y(150)),
        10,
        97,
        scale,
        plot,
      )!;
      final base = geometry.sections.map((s) => s.base).nonNulls.toList();
      final shifted =
          geometry.sections.map((s) => s.parallel).nonNulls.toList();
      expect(base.first.$1, Offset(20, scale.y(100)));
      expect(base.last.$2, Offset(80, scale.y(120)));
      expect(shifted.first.$1, Offset(50, scale.y(150)));
      expect(shifted.last.$2.dx,
          97); // Last revealed candle, not extrapolated past it.
      expect(shifted.last.$2.dy, closeTo(scale.y(150 + (97 - 50) / 3), 1e-9));
      final fill = geometry.sections
          .map((s) => s.band)
          .where((p) => p.isNotEmpty)
          .toList();
      expect(fill.first.first.dx, 50);
      expect(fill.last.last.dx, 80);
      expect(geometry.priceOffset, 40);
      expect(
          geometry.sections
              .any((s) => s.hit(Offset(65, scale.y(135)), fill: true)),
          isTrue);
      expect(
          geometry.sections
              .any((s) => s.hit(Offset(46, scale.y(135)), fill: true)),
          isFalse);
      expect(
          PineWitnessDrawingProjection.project(
              drawing, times.take(3).toList(), viewport, scale, plot),
          isNull);
    }
  });

  test('flat channel holds exact raw horizontal level and splits the pinch',
      () {
    const level = (openUtcMs: 2000, price: 110.0);
    const drawing = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.flatChannel,
        channelAnchor: level,
        channelExtendLeft: true,
        channelExtendRight: true);
    for (final scale in scales) {
      final geometry = PinePriceChannelGeometry.project(
        drawing,
        Offset(21, scale.y(100)),
        Offset(82, scale.y(120)),
        Offset(53, scale.y(110)),
        10,
        99,
        scale,
        plot,
      )!;
      final shifted =
          geometry.sections.map((s) => s.parallel).nonNulls.toList();
      expect(shifted.first.$1, Offset(10, scale.y(110)));
      expect(shifted.last.$2, Offset(99, scale.y(110)));
      expect(shifted.every((s) => s.$1.dy == s.$2.dy), isTrue);
      expect(shifted.any((s) => s.$2.dx == 51.5), isTrue);
      final model = PineWitnessDrawingProjection.project(
          drawing, times, viewport, scale, plot)!;
      expect(model.control!.dy, scale.y(110));
      expect(
          drawing.controlPoints(model.first, model.last, plot, model.control),
          hasLength(3));
      expect(
          PineWitnessDrawingProjection.project(
              drawing,
              times.where((t) => t != c.openUtcMs).toList(),
              viewport,
              scale,
              plot),
          isNull);
      const scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final stored = PineDrawingShelfCodec.encode(scope, [drawing], times);
      final returned =
          PineDrawingShelfCodec.decode(scope, stored, times).single;
      expect(returned.channelAnchor, level);
      expect(returned.channelExtendRight, isTrue);
      expect(returned.kind, PineWitnessDrawingKind.flatChannel);
    }
  });
}
