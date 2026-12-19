import 'dart:math' as math;

const previewCompareMinBars = 8;
const previewCompareMaxBars = 256;

enum PreviewCompareViewportPreset { all, latest, selection }

typedef PreviewCompareViewport = ({int first, int length, int selected});

/// Compute only positions in the currently admitted shared pair. No fetch,
/// timestamp inference or changes to the peer candle/price scales occur.
PreviewCompareViewport? previewCompareViewport(
  PreviewCompareViewportPreset preset, {
  required int count,
  required int selected,
}) {
  if (count < previewCompareMinBars || count > previewCompareMaxBars ||
      selected < 0 || selected >= count) return null;
  switch (preset) {
    case PreviewCompareViewportPreset.all:
      return (first: 0, length: count, selected: selected);
    case PreviewCompareViewportPreset.latest:
      final length = math.min(28, count);
      return (first: count - length, length: length, selected: count - 1);
    case PreviewCompareViewportPreset.selection:
      final length = math.min(12, count);
      final first = (selected - (length - 1) ~/ 2)
          .clamp(0, count - length).toInt();
      return (first: first, length: length, selected: selected);
  }
}

/// Excludes any partially visible candle at either viewport edge.
({int from, int end})? previewCompareResearchRange(
  double first, double length, int count,
) {
  if (count < previewCompareMinBars || count > previewCompareMaxBars ||
      !first.isFinite || !length.isFinite || first < 0 || length <= 0 ||
      first >= count || length > count) return null;
  final edge = first + length;
  if (edge > count + 1e-9) return null;
  final from = first.ceil(), end = math.min(count, edge.floor());
  return end - from < 2 ? null : (from: from, end: end);
}
