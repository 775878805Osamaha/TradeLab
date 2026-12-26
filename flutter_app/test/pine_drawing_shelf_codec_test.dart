import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');
  const times = [60000, 120000, 180000, 240000, 300000, 360000];
  test(
      'current tools round-trip shapes and position/style, scope remains exact',
      () {
    const a = (openUtcMs: 60000, price: 12.0);
    const b = (openUtcMs: 120000, price: 18.0);
    const c = (openUtcMs: 180000, price: 27.0);
    final all = [
      for (final kind in PineWitnessDrawingKind.values)
        PineWitnessTrend(
            kind == PineWitnessDrawingKind.anchoredText ? null : a,
            kind == PineWitnessDrawingKind.anchoredText ? null : (kind.singleAnchor || kind == PineWitnessDrawingKind.positionScenario)
                ? a
                : kind == PineWitnessDrawingKind.longPosition
                    ? (openUtcMs: b.openUtcMs, price: 8.0)
                    : kind == PineWitnessDrawingKind.signpost
                        ? (openUtcMs: a.openUtcMs, price: b.price)
                        : b,
            kind: kind,
            scenarioTarget: kind == PineWitnessDrawingKind.positionScenario ? (slots: 3, price: 81.0) : null,
            extraPathAnchors: kind.isWave ? [for (var j = 2; j < kind.waveLabels.length; j++) (openUtcMs: (j + 1) * 60000, price: j.isEven ? 11.0 : 20.0)] : const [],
            freehandSamples: kind.isFreehand ? [(anchor: a, fraction: .1), (anchor: b, fraction: -.2)] : const [],
            plotTextAnchor: kind == PineWitnessDrawingKind.anchoredText
                ? PinePlotTextAnchor.fromFractions(.3, .4, a.openUtcMs) : null,
            note: kind.requiresAnnotationText ? 'Local note' : '',
            fourthAnchor: kind.isHarmonic || kind == PineWitnessDrawingKind.doubleCurve ? (openUtcMs: 240000, price: 28.0) : null,
            fifthAnchor: kind.patternLabels.length == 5 ? (openUtcMs: 300000, price: 16.0) : null,
            channelAnchor: kind.isHarmonic ? (openUtcMs: 180000, price: 13.0) :
                kind == PineWitnessDrawingKind.shortPosition
                ? (openUtcMs: c.openUtcMs, price: 8.0)
                : kind.threeAnchors || kind == PineWitnessDrawingKind.doubleCurve
                    ? c
                    : null,
            strokeWidth: 3,
            palette: 2,
            positionLocked: true,
            levelMask: 36,
            pattern: kind.isFreehand ? PineWitnessLinePattern.solid : PineWitnessLinePattern.dotted,
            levels: PineWitnessFibLevels(
              [0, .236, .382, .5, .618, .786, 1],
              ['أ', '', '', '', '', '', ''],
            )),
    ];
    final encoded = PineDrawingShelfCodec.encode(scope, all, times);
    final decoded = PineDrawingShelfCodec.decode(scope, encoded, times);
    expect(PineDrawingShelfCodec.encode(scope, decoded, times), encoded);
    expect(
        PineDrawingShelfCodec.decode(scope, encoded, times)
            .map((drawing) => drawing.kind),
        all.map((drawing) => drawing.kind));
    expect(
        () => PineDrawingShelfCodec.decode(
            (symbol: 'BTCUSDT', timeframe: '1h'), encoded, times),
        throwsFormatException);
    expect(() => PineDrawingShelfCodec.decode(scope, encoded, [60000, 120000]),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    expect(
        () => PineDrawingShelfCodec.decode(
            scope, encoded.replaceFirst('"version":1', '"version":2'), times),
        throwsFormatException);
    expect(
        () => PineDrawingShelfCodec.decode(
            scope, ' ' * (PineDrawingShelfCodec.maxBytes + 1), times),
        throwsFormatException);
    expect(PineDrawingShelfStore.key((symbol: 'BTCUSDT', timeframe: '1D')),
        endsWith('BTCUSDT:1D'));
  });
}
