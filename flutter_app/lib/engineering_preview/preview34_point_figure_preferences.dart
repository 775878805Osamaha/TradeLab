typedef Preview34PointFigurePreset = ({
  bool atr,
  double box,
  int atrLength,
  int reversal,
  int zoom,
});

typedef Preview34PointFigureScope = ({String symbol, String interval});

const Preview34PointFigurePreset preview34DefaultPointFigurePreset =
    (atr: false, box: 1.0, atrLength: 14, reversal: 3, zoom: 2);

/// Save checked presentation parameters for this mounted chart only; never
/// persist the raw candle, grid anchor, inspected address, or scroll offset.
final class Preview34PointFigurePresets {
  static const capacity = 16;
  static const gridSizes = [14.0, 17.0, 20.0, 25.0, 31.0, 39.0];
  final _presets = <Preview34PointFigureScope, Preview34PointFigurePreset>{};

  Preview34PointFigurePreset forScope(Preview34PointFigureScope scope) =>
      _presets[scope] ?? preview34DefaultPointFigurePreset;

  void commit(
      Preview34PointFigureScope scope, Preview34PointFigurePreset value) {
    if (!value.box.isFinite ||
        value.box <= 0 ||
        value.box >= 1e10 ||
        value.atrLength < 2 ||
        value.atrLength > 100 ||
        value.reversal < 2 ||
        value.reversal > 100000000 ||
        value.zoom < 0 ||
        value.zoom >= gridSizes.length) {
      return;
    }
    _presets.remove(scope);
    _presets[scope] = value;
    if (_presets.length > capacity) _presets.remove(_presets.keys.first);
  }
}
