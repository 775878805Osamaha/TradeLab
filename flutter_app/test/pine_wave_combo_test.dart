import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const kind = PineWitnessDrawingKind.elliottTripleCombo;
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  const times = [1000, 22000, 40000, 90000, 100000, 120000, 180000];
  const anchors = [
    (openUtcMs: 1000, price: 125.0),
    (openUtcMs: 22000, price: 100.0),
    (openUtcMs: 40000, price: 112.0),
    (openUtcMs: 90000, price: 95.0),
    (openUtcMs: 100000, price: 104.0),
    (openUtcMs: 120000, price: 82.0),
  ];
  final original = PineWitnessTrend(anchors[0], anchors[1],
      kind: kind,
      extraPathAnchors: anchors.skip(2).toList(),
      patternLabelsVisible: false,
      waveConnectorAccent: true,
      palette: 2,
      positionLocked: true);

  test(
      'wave forms preserve pivots, appearance and lock; wrong cardinality cannot convert',
      () {
    expect(kind.compatibleWaveForms, [
      PineWitnessDrawingKind.elliottImpulse,
      PineWitnessDrawingKind.elliottTriangle,
      PineWitnessDrawingKind.elliottTripleCombo,
    ]);
    expect(PineWitnessDrawingKind.elliottDoubleCombo.compatibleWaveForms, [
      PineWitnessDrawingKind.elliottCorrection,
      PineWitnessDrawingKind.elliottDoubleCombo,
    ]);
    final converted =
        original.copyWith(waveForm: PineWitnessDrawingKind.elliottTriangle);
    expect(PineWaveGeometry.anchors(converted), anchors);
    expect(converted.positionLocked, isTrue);
    expect(converted.palette, 2);
    expect(converted.patternLabelsVisible, isFalse);
    expect(converted.waveConnectorAccent, isFalse);
    expect(original.sameAnchorsAndStyle(converted), isFalse);
    expect(
        () => original.copyWith(
            waveForm: PineWitnessDrawingKind.elliottDoubleCombo),
        throwsArgumentError);
  });

  test(
      'combo projects two different connector handles, with no future segments',
      () {
    const size = Size(250, 150);
    const viewport = ChartViewport(barWidth: 28, rightMarginBars: 1);
    const scale = ChartPriceScale(70, 180, 150, logarithmic: true);
    final wave =
        PineWaveGeometry.project(original, times, viewport, scale, size)!;
    expect(wave.labels, '0WXYXZ');
    expect(wave.legs, hasLength(5));
    expect([
      for (var i = 0; i < wave.labels.length; i++)
        if (wave.isConnector(i)) i
    ], [
      2,
      4
    ]);
    expect(wave.points[2], isNot(wave.points[4]));
    expect(wave.semanticPoint(2, arabic: false), 'Wave connector X 1');
    expect(wave.semanticPoint(4, arabic: false), 'Wave connector X 2');
    expect(
        PineWaveGeometry.project(
            original, times.take(5).toList(), viewport, scale, size),
        isNull);
  });

  test('v1 preserves the combo-only connector setting and exact raw pivots',
      () {
    final raw = PineDrawingShelfCodec.encode(scope, [original], times);
    final restored = PineDrawingShelfCodec.decode(scope, raw, times).single;
    expect(restored.waveConnectorAccent, isTrue);
    expect(PineWaveGeometry.anchors(restored), anchors);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(5).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final json = jsonDecode(raw) as Map;
    final row = (json['drawings'] as List).single as Map;
    row['kind'] = 'elliottTriangle';
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    row['kind'] = 'elliottTripleCombo';
    row['waveConnectorAccent'] = null;
    expect(() => PineDrawingShelfCodec.decode(scope, jsonEncode(json), times),
        throwsFormatException);
    row.remove('waveConnectorAccent');
    expect(
        PineDrawingShelfCodec.decode(scope, jsonEncode(json), times)
            .single
            .waveConnectorAccent,
        isFalse);
  });
}
