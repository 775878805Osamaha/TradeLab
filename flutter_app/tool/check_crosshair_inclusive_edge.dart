import 'dart:io';
import '../lib/chart/chart_viewport.dart';

void main() {
  var checks = 0;
  for (final spacing in [4.0, 8.0, 16.0, 32.0, 7.1, 16.71, 3.14]) {
    for (final width in [80.0, 128.0, 320.0, 187.37]) {
      for (var offset = 0; offset < 32; offset++) {
        final viewport = ChartViewport(
          barWidth: spacing, scrollBars: offset + .5, rightMarginBars: 0);
        for (final x in [0.0, width / 4, width / 2, width * .75, width]) {
          int? expected;
          var best = double.infinity;
          for (var i = 0; i < 64; i++) {
            final center = viewport.chartX(index: i, candleCount: 64, plotWidth: width);
            if (center < 0 || center > width) continue;
            final distance = (center - x).abs();
            if (distance <= best) {
              best = distance;
              expected = i;
            }
          }
          final actual = ChartCrosshairSnap.resolve(viewport: viewport, touchX: x,
            plotWidth: width, candleCount: 64, stickToVisible: true);
          if (actual.index != expected) {
            throw StateError('width=$width spacing=$spacing offset=$offset x=$x: $actual != $expected');
          }
          checks++;
        }
      }
    }
  }
  stdout.writeln('$checks inclusive viewport edge comparisons passed');
}
