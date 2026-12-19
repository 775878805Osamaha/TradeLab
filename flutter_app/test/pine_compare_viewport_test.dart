import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_compare_viewport.dart';

void main() {
  test('viewport preserves observed positions or selects the admitted tail', () {
    PreviewCompareViewport? get(PreviewCompareViewportPreset preset, int cursor,
        {int count = 60}) =>
      previewCompareViewport(preset, count: count, selected: cursor);
    expect(get(PreviewCompareViewportPreset.all, 0),
        (first: 0, length: 60, selected: 0));
    expect(get(PreviewCompareViewportPreset.latest, 0),
        (first: 32, length: 28, selected: 59));
    expect(get(PreviewCompareViewportPreset.selection, 0),
        (first: 0, length: 12, selected: 0));
    expect(get(PreviewCompareViewportPreset.selection, 30),
        (first: 25, length: 12, selected: 30));
    expect(get(PreviewCompareViewportPreset.selection, 59),
        (first: 48, length: 12, selected: 59));
    expect(get(PreviewCompareViewportPreset.selection, 7, count: 8),
        (first: 0, length: 8, selected: 7));
    expect(get(PreviewCompareViewportPreset.latest, 4, count: 8),
        (first: 0, length: 8, selected: 7));
  });
  test('out of scope counts and selections never produce a view', () {
    for (final mode in PreviewCompareViewportPreset.values) {
      expect(previewCompareViewport(mode, count: 7, selected: 0), isNull);
      expect(previewCompareViewport(mode, count: 257, selected: 0), isNull);
      expect(previewCompareViewport(mode, count: 8, selected: -1), isNull);
      expect(previewCompareViewport(mode, count: 8, selected: 8), isNull);
    }
  });
}
