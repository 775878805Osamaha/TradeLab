import 'dart:io';
import '../lib/chart/chart_viewport.dart';

void main() {
  var checks = 0;
  for (final spacing in [2.0, 4.0, 8.0, 16.0, 24.0]) {
    for (final width in [240.0, 390.0, 540.0, 820.0]) {
      for (var index = 240; index < 424; index++) {
        final start = ChartViewport(barWidth: spacing, rightMarginBars: 4);
        final focused = start.focusBar(index: index, plotWidth: width, candleCount: 500);
        final x = focused.chartX(index: index, plotWidth: width, candleCount: 500);
        if ((x - width / 2).abs() > 1e-9 ||
            focused.barWidth != start.barWidth ||
            focused.rightMarginBars != start.rightMarginBars) {
          throw StateError('Invalid focus at $index for $width/$spacing: $x');
        }
        checks++;
      }
    }
  }
  final extreme = ChartViewport(barWidth: double.maxFinite).focusBar(
    index: 1, plotWidth: double.maxFinite, candleCount: 3,
  );
  if (extreme.scrollBars != 1) throw StateError('Width ratio must not overflow');
  checks++;
  for (final invalid in [
    const ChartViewport(barWidth: double.minPositive),
    const ChartViewport(scrollBars: double.nan),
    const ChartViewport(rightMarginBars: double.infinity),
  ]) {
    if (!identical(invalid, invalid.focusBar(
      index: 1, plotWidth: 390, candleCount: 3,
    ))) throw StateError('Bad geometry must not overwrite viewport');
    checks++;
  }
  stdout.writeln('$checks chart focus geometry cases passed');
}
