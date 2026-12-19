import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

class _CountingTimes extends ListBase<int> {
  _CountingTimes(int count) : _times = List.generate(count, (i) => 60000 * i);
  final List<int> _times;
  int reads = 0;
  @override
  int get length => _times.length;
  @override
  set length(int value) => throw UnsupportedError('immutable');
  @override
  int operator [](int index) {
    reads++;
    return _times[index];
  }

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('immutable');
}

void main() {
  const viewport = ChartViewport(
    barWidth: 12,
    scrollBars: 20,
    rightMarginBars: 2,
  );
  const plot = Size(315, 290);
  const scale = ChartPriceScale(
    20,
    260,
    290,
    logarithmic: true,
    inverted: true,
  );
  final drawings = List.generate(64, (i) {
    final time = 60000 * (870 + i * 2);
    return PineWitnessTrend(
      (openUtcMs: time, price: 45),
      (openUtcMs: time + 120000, price: 80),
      kind: PineWitnessDrawingKind.channel,
      channelAnchor: (openUtcMs: time + 60000, price: 130),
    );
  });

  test('same projection for legacy paint and handle hit geometry', () {
    final times = _CountingTimes(1024);
    final raw = List.generate(
        times.length,
        (i) => TradeCandle(40, 120, 30, 60 + (i % 20).toDouble(),
            sourceVolume: (i + 1).toDouble()));
    for (final inverted in [false, true]) {
      for (final logarithmic in [false, true]) {
        final usedScale = ChartPriceScale(
          20,
          260,
          290,
          logarithmic: logarithmic,
          inverted: inverted,
        );
        for (final kind in PineWitnessDrawingKind.values) {
          final first =
              (openUtcMs: 992 * 60000, price: kind.isPosition ? 70.0 : 45.0);
          final line = PineWitnessTrend(
            kind == PineWitnessDrawingKind.anchoredText ? null : first,
            kind == PineWitnessDrawingKind.anchoredText ? null : (kind.singleAnchor || kind == PineWitnessDrawingKind.positionScenario) && kind != PineWitnessDrawingKind.horizontal
                ? first
                : (
                    openUtcMs: (kind == PineWitnessDrawingKind.signpost ? 992 : kind.isHarmonic || kind.isWave ? 993 : 997) * 60000,
                    price: kind == PineWitnessDrawingKind.longPosition
                        ? 50.0
                        : 80.0
                  ),
            kind: kind,
            scenarioTarget: kind == PineWitnessDrawingKind.positionScenario ? (slots: 3, price: 81.0) : null,
            extraPathAnchors: kind.isWave ? [for (var j = 2; j < kind.waveLabels.length; j++) (openUtcMs: (992 + j) * 60000, price: j.isEven ? 55.0 : 90.0)] : const [],
            freehandSamples: kind.isFreehand ? [(anchor: first, fraction: .1), (anchor: (openUtcMs: 997 * 60000, price: 80.0), fraction: -.2)] : const [],
            plotTextAnchor: kind == PineWitnessDrawingKind.anchoredText
                ? PinePlotTextAnchor.fromFractions(.3, .4, first.openUtcMs) : null,
            note: kind.requiresAnnotationText ? 'Local note' : '',
            fourthAnchor: kind.isHarmonic || kind == PineWitnessDrawingKind.doubleCurve ? (openUtcMs: 997 * 60000, price: 140.0) : null,
            fifthAnchor: kind.patternLabels.length == 5 ? (openUtcMs: 999 * 60000, price: 63.0) : null,
            channelAnchor: kind.isHarmonic ? (openUtcMs: 995 * 60000, price: 50.0) : kind.threeAnchors || kind == PineWitnessDrawingKind.doubleCurve
                ? (
                    openUtcMs: 995 * 60000,
                    price: kind == PineWitnessDrawingKind.shortPosition
                        ? 45.0
                        : 130.0
                  )
                : null,
          );
          final current = PineWitnessDrawingProjection.project(
            line,
            times,
            viewport,
            usedScale,
            plot,
            rawCandles: raw,
          )!;
          expect((
            current.first,
            current.last,
          ), line.endpoints(times, viewport, usedScale, plot, rawCandles: raw));
          expect(
            current.parallel,
            line.channelProjection(times, viewport, usedScale, plot),
          );
        }
      }
    }
  });

  test(
    'edited drawing only is reprojected; reveal and transforms revoke cache',
    () {
      final times = _CountingTimes(1024);
      final before = PineWitnessDrawingLayout.build(
        drawings,
        times,
        viewport,
        scale,
        plot,
      );
      final initReads = times.reads;
      final old = drawings[62];
      final changed = old.copyWith(
        first: (openUtcMs: old.first.openUtcMs, price: 57),
      );
      final updated = [...drawings]..[62] = changed;
      final after = PineWitnessDrawingLayout.build(
        updated,
        times,
        viewport,
        scale,
        plot,
        previous: before,
      );
      expect(
        after.forDrawing(drawings[0]),
        same(before.forDrawing(drawings[0])),
      );
      expect(
        after.forDrawing(changed)!.first,
        isNot(before.forDrawing(old)!.first),
      );
      expect(after.contains(old), isFalse);
      expect(times.reads - initReads, lessThanOrEqualTo(initReads ~/ 32));
      expect(
        PineWitnessDrawingLayout.build(
          updated,
          times,
          viewport,
          scale,
          plot,
          previous: after,
        ),
        same(after),
      );

      final clippedTimes = _CountingTimes(995);
      final rewind = PineWitnessDrawingLayout.build(
        updated,
        clippedTimes,
        viewport,
        scale,
        plot,
        previous: after,
      );
      expect(rewind.forDrawing(drawings[63]), isNull);
      expect(
        rewind.forDrawing(drawings[0])!.first,
        isNot(after.forDrawing(drawings[0])!.first),
      );
      final adjustedScale = scale.withHeight(280);
      final resized = PineWitnessDrawingLayout.build(
        updated,
        times,
        viewport,
        adjustedScale,
        const Size(315, 280),
        previous: after,
      );
      expect(
        resized.forDrawing(drawings[0])!.first,
        isNot(after.forDrawing(drawings[0])!.first),
      );
    },
  );

  test('offscreen labels are not clamped into the plot', () {
    final visible = PineWitnessDrawingProjection.hasVisibleExtent;
    expect(
        visible(const Offset(-800, 60), const Offset(-4, 60), plot), isFalse);
    expect(
        visible(const Offset(318, 60), const Offset(500, 60), plot), isFalse);
    expect(visible(const Offset(-40, 60), const Offset(25, 60), plot), isTrue);
    expect(
        visible(const Offset(200, 50), const Offset(200, 100), plot), isTrue);
    expect(
        visible(const Offset(0, 295), const Offset(300, 500), plot), isFalse);
  });

  test('64-channel work bound measured over 32 revisions', () {
    final baseTimes = _CountingTimes(1024),
        candidateTimes = _CountingTimes(1024);
    PineWitnessDrawingLayout? previous;
    for (var step = 0; step < 32; step++) {
      final source = drawings[62];
      final list = [...drawings]..[62] = source.copyWith(
          first: (openUtcMs: source.first.openUtcMs, price: 49.0 + step),
        );
      for (final line in list) {
        expect(line.endpoints(baseTimes, viewport, scale, plot), isNotNull);
        expect(
          line.channelProjection(baseTimes, viewport, scale, plot),
          isNotNull,
        );
      }
      previous = PineWitnessDrawingLayout.build(
        list,
        candidateTimes,
        viewport,
        scale,
        plot,
        previous: previous,
      );
      for (final line in list) {
        expect(previous.forDrawing(line), isNotNull);
      }
    }
    print(
      '64 channels × 32 drawing revisions: timestamp lookups '
      '${baseTimes.reads} legacy → ${candidateTimes.reads} candidate',
    );
    expect(candidateTimes.reads * 20, lessThan(baseTimes.reads));
  });
}
