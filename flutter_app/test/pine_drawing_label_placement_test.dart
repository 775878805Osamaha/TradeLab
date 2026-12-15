import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';

void main() {
  test('measured footprint moves just below the actual legend band', () {
    for (final (height, volume, extent) in const [
      (220.0, true, 66.0),
      (170.0, false, 51.0),
      (119.0, true, 0.0),
    ]) {
      final band = PineWitnessLegendPainter.compactBandHeight(height, volume);
      expect(band, extent);
      final rect = PineDrawingLabelPlacement.place(
        preferred: const Offset(52, 5),
        measured: const Size(82, 19),
        clip: Rect.fromLTWH(0, 0, 160, height),
        legendBand: band,
      )!;
      expect(rect.left, 52);
      expect(rect.top, band == 0 ? 5 : band + 2);
      expect(rect.size, const Size(82, 19));
    }
  });

  test('dense compact labels respect real widths and their revealed clip', () {
    const limit = Rect.fromLTWH(4, 0, 97, 150);
    const occupied = [
      Rect.fromLTWH(14, 68, 53, 13),
      Rect.fromLTWH(12, 83, 52, 16),
    ];
    final placed = PineDrawingLabelPlacement.place(
      preferred: const Offset(18, 3),
      measured: const Size(65, 14),
      clip: limit,
      legendBand: 66,
      occupied: occupied,
    )!;
    expect(placed.top, 101);
    expect(occupied.any(placed.overlaps), isFalse);
    expect(limit.contains(placed.center), isTrue);
    expect(placed.right, lessThanOrEqualTo(limit.right));
    expect(
        PineDrawingLabelPlacement.place(
            preferred: Offset.zero,
            measured: const Size(110, 14),
            clip: limit,
            legendBand: 66),
        isNull);
    expect(
        PineDrawingLabelPlacement.place(
            preferred: Offset.zero,
            measured: const Size(65, 90),
            clip: limit,
            legendBand: 66),
        isNull);
  });
  test('a short blocker cannot hide the bottom of a taller overlapping card',
      () {
    final gap = PineDrawingLabelPlacement.place(
      preferred: const Offset(20, 110),
      measured: const Size(60, 14),
      clip: const Rect.fromLTWH(0, 0, 120, 139),
      legendBand: 66,
      occupied: const [
        Rect.fromLTWH(12, 70, 78, 62),
        Rect.fromLTWH(16, 88, 72, 12),
      ],
    );
    expect(gap, isNull);
  });
}
