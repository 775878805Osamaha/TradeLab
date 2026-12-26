/// Line Break presentation preferences. No source row, timestamps, or
/// synthetic event address is persisted across chart switches.
typedef Preview34LineBreakPreset = ({int lookback, int zoom});
typedef Preview34LineBreakScope = ({String symbol, String interval});

const preview34DefaultLineBreakPreset = (lookback: 3, zoom: 1);

final class Preview34LineBreakPresets {
  static const capacity = 16;
  static const lookbacks = [1, 2, 3, 5];
  static const zoomSteps = [12.0, 21.0, 35.0, 52.0];
  final _remembered = <Preview34LineBreakScope, Preview34LineBreakPreset>{};

  Preview34LineBreakPreset forScope(Preview34LineBreakScope key) =>
      _remembered[key] ?? preview34DefaultLineBreakPreset;

  void commit(Preview34LineBreakScope key, Preview34LineBreakPreset preset) {
    if (!lookbacks.contains(preset.lookback) ||
        preset.zoom < 0 ||
        preset.zoom >= zoomSteps.length) {
      return;
    }
    _remembered.remove(key);
    _remembered[key] = preset;
    if (_remembered.length > capacity) {
      _remembered.remove(_remembered.keys.first);
    }
  }
}
