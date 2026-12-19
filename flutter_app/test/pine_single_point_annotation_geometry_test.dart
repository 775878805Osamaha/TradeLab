import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 1000, 4000, 7000, 11000];
  const viewport = ChartViewport(barWidth: 23, rightMarginBars: 1);
  const plot = Size(220, 130);
  const point = (openUtcMs: 11000, price: 123.456789);
  const label =
      PineWitnessTrend(point, point, kind: PineWitnessDrawingKind.priceLabel);
  const pin = PineWitnessTrend(point, point,
      kind: PineWitnessDrawingKind.pin, note: 'Local marker');
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  testWidgets(
      'one live source can place a bounded price label on the final known candle',
      (_) async {
    for (final scale in const [
      ChartPriceScale(90, 190, 130),
      ChartPriceScale(90, 190, 130, logarithmic: true, inverted: true),
    ]) {
      final view = PineWitnessDrawingProjection.project(
          label, times, viewport, scale, plot)!;
      final model = view.annotation!;
      expect(view.first, view.last);
      expect(model.point.dx, model.clip.right);
      final card =
          model.layout(label, null, TextDirection.ltr, priceDigits: 2)!;
      try {
        expect(card.text.text!.toPlainText(), 'Price: 123.46');
        expect(card.box.right, lessThanOrEqualTo(model.clip.right));
        expect(model.hit(card, card.box.center), isTrue);
        expect(
            model.hit(card, Offset(model.clip.right + 1, card.box.center.dy)),
            isFalse);
        expect(PinePriceAnnotationGeometry.content(label, arabic: false),
            'Price: 123.456789');
      } finally {
        card.dispose();
      }
      for (final mark in [pin, label]) {
        expect(
            PineWitnessDrawingProjection.project(
                mark, times.take(4).toList(), viewport, scale, plot),
            isNull);
      }
    }
  });

  test(
      'single anchors and pin text survive version-one shelf; open state is not stored',
      () {
    final raw = PineDrawingShelfCodec.encode(scope, [label, pin], times);
    final restored = PineDrawingShelfCodec.decode(scope, raw, times);
    expect(restored.first.first, point);
    expect(restored.last.first, restored.last.last);
    expect(restored.last.note, 'Local marker');
    expect(raw, isNot(contains('openPin')));
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final altered = jsonDecode(raw) as Map;
    (altered['drawings'] as List).last['last'] = [7000, 123.456789];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(altered), times),
        throwsFormatException);
  });
}
