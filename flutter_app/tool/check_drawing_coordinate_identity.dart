import 'dart:io';

import '../lib/chart/chart_annotations.dart';
import '../lib/chart/chart_coordinate_input.dart';

void main() {
  var count = 0;
  for (final tool in ChartDrawingTool.values) {
    for (var index = 0; index < 64; index++) {
      final start = ChartAnchor(index, index + 10.25);
      final end = tool.oneAnchor ? start : ChartAnchor(index + 2, 125.5);
      final third = tool.threeAnchors ? ChartAnchor(index + 3, 129) : null;
      final pattern = ChartPattern(tool: tool, start: start, end: end,
          offsetAnchor: third, colorValue: 0xff30a3ff, strokeWidth: 3);
      ChartAnchor copied(ChartAnchor a) => ChartAnchor(
          parseChartCandleOrdinal((a.index + 1).toString(), 70)! - 1,
          parseChartCoordinatePrice(a.price.toString())!);
      final unchanged = pattern.withCoordinates(first: copied(start),
          last: copied(end), third: third == null ? null : copied(third),
          revealedCount: 70);
      if (!identical(unchanged, pattern)) {
        throw StateError('Identity changed for identical coordinates: $tool');
      }
      final edited = pattern.withCoordinates(
          first: ChartAnchor(start.index, start.price + .25), last: copied(end),
          third: third == null ? null : copied(third), revealedCount: 70)!;
      if (identical(edited, pattern) || edited.start.price != start.price + .25 ||
          edited.strokeWidth != pattern.strokeWidth ||
          edited.colorValue != pattern.colorValue ||
          (tool.oneAnchor
            ? !identical(edited.start, edited.end)
            : !identical(edited.end, end)) ||
          !identical(edited.offsetAnchor, third)) {
        throw StateError('A real coordinate change was dropped: $tool');
      }
      final outside = pattern.withCoordinates(first: start, last: end,
          third: third, revealedCount: index);
      if (outside != null) throw StateError('Admitted an unrevealed anchor');
      count += 3;
    }
  }
  stdout.writeln('$count drawing coordinate identity/validation cases passed');
}
