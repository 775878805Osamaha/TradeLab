import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('compact crosshair badge stays in its measured ruler and plot width', () {
    const plot = Size(176, 320);
    for (final height in [16.0, 22.0, 28.0, 60.0]) {
      final chart = Size(240, plot.height + height);
      for (final x in [0.0, 88.0, 175.0]) {
        final rect = PineWitnessAxisBadges.crosshairTimeRect(x, plot, chart)!;
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(plot.width));
        expect(rect.top, greaterThan(plot.height));
        expect(rect.bottom, lessThan(chart.height));
        expect(rect.center.dy, plot.height + height / 2);
      }
    }
    expect(PineWitnessAxisBadges.crosshairTimeRect(30, plot, plot), isNull);
  });

  test('a volume competing with price moves beyond the date labels', () {
    final slot = PineWitnessAxisBadges.volumeSlot(
      volumeY: 388.5,
      priceY: 388.5,
      plotHeight: 518,
      chartHeight: 540,
      tickYs: [308, 388.5, 440],
    )!;
    expect(slot, (y: 529.0, inGutter: true));
    expect(slot.y - PineWitnessAxisBadges.chipHeight / 2, greaterThan(518));
    expect(slot.y + PineWitnessAxisBadges.chipHeight / 2, lessThan(540));
  });

  test('ticks keep priority; an unobstructed volume badge stays anchored', () {
    ({double y, bool inGutter})? slot(double y, {double bottom = 540}) =>
        PineWitnessAxisBadges.volumeSlot(
          volumeY: y,
          priceY: 340,
          plotHeight: 518,
          chartHeight: bottom,
          tickYs: const [340, 392, 480],
        );
    expect(slot(410), (y: 410.0, inGutter: false));
    expect(slot(401), (y: 529.0, inGutter: true));
    expect(slot(519), (y: 529.0, inGutter: true));
    expect(slot(401, bottom: 534), isNull);
  });
}
