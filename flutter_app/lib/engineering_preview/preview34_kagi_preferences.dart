/// Per-chart, session-only Kagi settings. No prices or source cursor.
typedef Preview34KagiPreset = ({
  bool causalAtr,
  double absolute,
  int atrLength,
});

const Preview34KagiPreset preview34DefaultKagiPreset = (
  causalAtr: false,
  absolute: 1.0,
  atrLength: 14,
);

typedef Preview34KagiScope = ({String symbol, String interval});

final class Preview34KagiPresets {
  static const capacity = 16;
  final _remembered = <Preview34KagiScope, Preview34KagiPreset>{};

  Preview34KagiPreset forScope(Preview34KagiScope key) =>
      _remembered[key] ?? preview34DefaultKagiPreset;

  void commit(Preview34KagiScope key, Preview34KagiPreset preset) {
    _remembered.remove(key);
    _remembered[key] = preset;
    if (_remembered.length > capacity) {
      _remembered.remove(_remembered.keys.first);
    }
  }
}
