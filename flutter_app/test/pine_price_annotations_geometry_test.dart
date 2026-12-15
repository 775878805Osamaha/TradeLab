import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 1000, 4000, 7000, 11000];
  const viewport = ChartViewport(barWidth: 23, rightMarginBars: 1);
  const plot = Size(220, 130);
  const p = (openUtcMs: 1000, price: 123.456789);
  const q = (openUtcMs: 11000, price: 170.0);
  const priceNote = PineWitnessTrend(p, q,
      kind: PineWitnessDrawingKind.priceNote, note: 'Original note');
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  const style = TextStyle(fontSize: 11);

  testWidgets(
      'a card at the reveal fence shows exact anchor price, never text coordinates',
      (_) async {
    for (final scale in const [
      ChartPriceScale(90, 190, 130),
      ChartPriceScale(90, 190, 130, logarithmic: true, inverted: true),
    ]) {
      final model = PineWitnessDrawingProjection.project(
          priceNote, times, viewport, scale, plot)!;
      final shape = model.annotation!;
      expect(shape.labelPoint.dx, shape.clip.right);
      final card =
          shape.layout(priceNote, style, TextDirection.ltr, priceDigits: 2)!;
      try {
        expect(card.box.right, lessThanOrEqualTo(shape.clip.right));
        expect(card.text.text!.toPlainText(), 'Price: 123.46\nOriginal note');
        expect(shape.hit(card, card.box.center), isTrue);
        expect(
            shape.hit(card, Offset(shape.clip.right + 1, card.box.center.dy)),
            isFalse);
        expect(shape.hit(card, Offset.lerp(shape.point, card.leaderEnd, .5)!),
            isTrue);
      } finally {
        card.dispose();
      }
      expect(
          PineWitnessDrawingProjection.project(
              priceNote, times.take(4).toList(), viewport, scale, plot),
          isNull);
    }
  });

  test(
      'visible precision follows chart chrome but cannot erase nonzero raw prices',
      () {
    expect(PinePriceAnnotationGeometry.formattedPrice(12345.678901, 4),
        '12,345.6789');
    expect(PinePriceAnnotationGeometry.formattedPrice(12.345, 0), '12');
    expect(PinePriceAnnotationGeometry.formattedPrice(.0000012345, 2),
        '0.0000012345');
    expect(PinePriceAnnotationGeometry.formattedPrice(1.234567891e22, 2),
        '1.2345679e+22');
    expect(PinePriceAnnotationGeometry.formattedPrice(0, 2), '0.00');
    expect(PinePriceAnnotationGeometry.content(priceNote, arabic: false),
        'Price: 123.456789\nOriginal note');
  });

  test(
      'callout has only user text; the bounded shelf rejects a blank or unrevealed coordinate',
      () {
    final callout = priceNote.copyWith(note: 'خبر محلي');
    const text = PineWitnessTrend(p, q,
        kind: PineWitnessDrawingKind.callout, note: 'خبر محلي');
    expect(PinePriceAnnotationGeometry.content(text, arabic: true), text.note);
    expect(PinePriceAnnotationGeometry.content(callout, arabic: true),
        contains('123.456789'));
    final raw = PineDrawingShelfCodec.encode(scope, [text], times);
    final copy = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(copy.note, text.note);
    expect(copy.first, p);
    expect(copy.last, q);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final tampered = jsonDecode(raw) as Map;
    (tampered['drawings'] as List).first['note'] = '   ';
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(tampered), times),
        throwsFormatException);
  });
}
