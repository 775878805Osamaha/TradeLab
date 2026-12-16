import '../pine_runtime/pine_close_kagi.dart';

/// Per-chart, session-only Kagi settings. No prices or source cursor.
typedef Preview34KagiPreset = ({
  bool causalAtr,
  bool causalPercentage,
  double absolute,
  int atrLength,
  int percentBps,
});

const Preview34KagiPreset preview34DefaultKagiPreset = (
  causalAtr: false,
  causalPercentage: false,
  absolute: 1.0,
  atrLength: 14,
  percentBps: 100,
);

typedef Preview34KagiScope = ({String symbol, String interval});

final class Preview34KagiPresets {
  static const capacity = 16;
  static const defaultZoom = 1;
  static const zoomSteps = [18.0, 30.0, 52.0, 76.0];
  final _zoom = <Preview34KagiScope, int>{};
  final _witnesses = <Preview34KagiScope, KagiRawWitness>{};
  final _remembered = <Preview34KagiScope, Preview34KagiPreset>{};

  Preview34KagiPreset forScope(Preview34KagiScope key) =>
      _remembered[key] ?? preview34DefaultKagiPreset;

  /// Discrete presentation only; no offset, raw data or synthetic address.
  int zoomFor(Preview34KagiScope scope) => _zoom[scope] ?? defaultZoom;

  void commitZoom(Preview34KagiScope scope, int value) {
    if (value < 0 || value >= zoomSteps.length) return;
    _zoom.remove(scope);
    _zoom[scope] = value;
    if (_zoom.length > capacity) _zoom.remove(_zoom.keys.first);
  }

  KagiRawWitness? witnessFor(Preview34KagiScope key) => _witnesses[key];

  void commitWitness(Preview34KagiScope key, KagiRawWitness witness) {
    _witnesses.remove(key);
    _witnesses[key] = witness;
    if (_witnesses.length > capacity) _witnesses.remove(_witnesses.keys.first);
  }

  void commit(Preview34KagiScope key, Preview34KagiPreset preset) {
    if ((preset.causalAtr && preset.causalPercentage) ||
        preset.percentBps < 1 ||
        preset.percentBps > 10000) return;
    _remembered.remove(key);
    _remembered[key] = preset;
    if (_remembered.length > capacity) {
      _remembered.remove(_remembered.keys.first);
    }
  }
}
