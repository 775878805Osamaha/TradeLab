import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 1000, 4000, 7000, 11000, 16000];
  const point = (openUtcMs: 7000, price: 125.25);
  const label = (openUtcMs: 7000, price: 170.125);
  const text = PineWitnessTrend(point, point,
      kind: PineWitnessDrawingKind.chartText, note: 'Candle note');
  const signpost = PineWitnessTrend(point, label,
      kind: PineWitnessDrawingKind.signpost, note: 'جلسة الاختبار');
  const plot = Size(220, 160);
  const scale =
      ChartPriceScale(80, 220, 160, logarithmic: true, inverted: true);
  const view = ChartViewport(barWidth: 26, rightMarginBars: 1);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  testWidgets(
      'text follows a real candle; changing zoom/pan never moves the vertical leader sideways',
      (_) async {
    Offset? old;
    for (final window in const [
      view,
      ChartViewport(barWidth: 38, scrollBars: 1, rightMarginBars: 1),
    ]) {
      final expected = Offset(
          220 - (2 + 1 + .5 - window.scrollBars) * window.barWidth,
          scale.y(point.price));
      final first = PineWitnessDrawingProjection.project(
          text, times, window, scale, plot)!;
      final second = PineWitnessDrawingProjection.project(
          signpost, times, window, scale, plot)!;
      expect(first.first.dx, closeTo(expected.dx, .000001));
      expect(first.first.dy, expected.dy);
      expect(first.first, first.last);
      expect(first.annotation!.hasLeader, isFalse);
      expect(second.first, first.first);
      expect(second.last.dx, first.first.dx);
      expect(second.last.dy, scale.y(label.price));
      expect(first.first, isNot(old));
      old = first.first;
      final geometry = second.annotation!;
      final card = geometry.layout(
          signpost, const TextStyle(fontSize: 11), TextDirection.rtl)!;
      try {
        expect(card.leaderEnd.dx, geometry.point.dx);
        expect(
            geometry.hit(
                card, Offset.lerp(geometry.point, card.leaderEnd, .5)!),
            isTrue);
        expect(
            geometry.hit(
                card, Offset(geometry.clip.right + 1, card.box.center.dy)),
            isFalse);
      } finally {
        card.dispose();
      }
    }
    for (final item in [text, signpost]) {
      expect(
          PineWitnessDrawingProjection.project(
              item, times.take(3).toList(), view, scale, plot),
          isNull);
    }
  });

  test(
      'the v1 shelf round-trips the actual anchor and rejects blanks and diagonal signposts',
      () {
    final raw = PineDrawingShelfCodec.encode(scope, [text, signpost], times);
    final decoded = PineDrawingShelfCodec.decode(scope, raw, times);
    expect(decoded.first.first, point);
    expect(decoded.last.last, label);
    expect(decoded.last.note, signpost.note);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(3).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final data = jsonDecode(raw) as Map;
    final entries = data['drawings'] as List;
    entries.last['last'] = [11000, label.price];
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(data), times),
        throwsFormatException);
    entries.last['last'] = [label.openUtcMs, label.price];
    entries.first['note'] = '  ';
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(data), times),
        throwsFormatException);
  });
}
