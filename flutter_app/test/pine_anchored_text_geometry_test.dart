import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const original = [1000, 4000, 7000, 11000, 16000];
  const revealAfterMissingBar = [1000, 4000, 8000, 18000];
  const plot = Size(240, 160);
  const viewport = ChartViewport(barWidth: 32, rightMarginBars: 4);
  const scale = ChartPriceScale(1, 100, 160);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  final anchor = PinePlotTextAnchor.pick(const Offset(216, 40), plot, 16000)!;
  final note = PineWitnessTrend(null, null,
      kind: PineWitnessDrawingKind.anchoredText,
      note: 'ثابت على الشاشة',
      plotTextAnchor: anchor);

  testWidgets(
      'fixed text uses plot space even in future whitespace, not fake market coordinates',
      (_) async {
    // At x=216 the market pick has no bar: this remains only user text.
    expect(
        PineWitnessTrend.pick(
            const Offset(216, 40), original, viewport, scale, plot),
        isNull);
    final first = PineWitnessDrawingProjection.project(
        note, original, viewport, scale, plot)!;
    expect(first.first, const Offset(216, 40));
    expect(first.last, first.first);
    final adjusted = PineWitnessDrawingProjection.project(
      note,
      revealAfterMissingBar,
      const ChartViewport(barWidth: 46, scrollBars: 5, rightMarginBars: 1),
      const ChartPriceScale(0.1, 10000, 160, logarithmic: true, inverted: true),
      plot,
    )!;
    expect(adjusted.first, first.first);
    final resized = PineWitnessDrawingProjection.project(
        note, original, viewport, scale, const Size(120, 80))!;
    expect(resized.first, const Offset(108, 20));
    final card = adjusted.annotation!
        .layout(note, const TextStyle(fontSize: 11), TextDirection.rtl)!;
    try {
      expect(card.box.right, lessThanOrEqualTo(plot.width));
      expect(adjusted.annotation!.hit(card, card.box.center), isTrue);
      expect(
          adjusted.annotation!.hit(card, Offset(plot.width + 1, 40)), isFalse);
      expect(adjusted.annotation!.hasLeader, isFalse);
    } finally {
      card.dispose();
    }
    expect(
        PineWitnessDrawingProjection.project(
            note, original.take(4).toList(), viewport, scale, plot),
        isNull);
    final edited = note.copyWith(
        plotTextAnchor: anchor.availableFrom(18000), note: 'نص أحدث');
    expect(
        PineWitnessDrawingProjection.project(
            edited, original, viewport, scale, plot),
        isNull);
  });

  test(
      'v1 has neither market endpoint, and rejects mixed anchors, forged kind and unbounded position',
      () {
    final raw = PineDrawingShelfCodec.encode(scope, [note], original);
    final json = jsonDecode(raw) as Map;
    final drawing = (json['drawings'] as List).single as Map;
    expect(json['version'], 1);
    expect(drawing.containsKey('first'), isFalse);
    expect(drawing.containsKey('last'), isFalse);
    expect(drawing['plotPoint'], [.9, .25]);
    expect(drawing['availableFrom'], 16000);
    final restored =
        PineDrawingShelfCodec.decode(scope, raw, revealAfterMissingBar).single;
    expect(restored.note, note.note);
    expect(restored.plotTextAnchor!.fraction, anchor.fraction);
    expect(
        () =>
            PineDrawingShelfCodec.decode(scope, raw, original.take(4).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    drawing['first'] = [16000, 1.2];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(json), original),
        throwsFormatException);
    drawing.remove('first');
    drawing['kind'] = 'chartText';
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(json), original),
        throwsFormatException);
    drawing['kind'] = 'anchoredText';
    drawing['plotPoint'] = [1.001, .25];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(json), original),
        throwsFormatException);
    drawing['plotPoint'] = [.9, .25];
    drawing['availableFrom'] = -1;
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(json), original),
        throwsFormatException);
    expect(PinePlotTextAnchor.fromFractions(double.nan, .25, 1000), isNull);
  });
}
