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
