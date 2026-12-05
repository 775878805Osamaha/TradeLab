import 'dart:convert';

import 'chart_indicator_preferences.dart';
import 'chart_panel_settings.dart';
import 'chart_scale_settings.dart';
import 'chart_symbol_settings.dart';
import 'chart_type_sheet.dart';

/// Presentation only: no candles, account IDs, orders, drawings or Replay state.
class ChartLayoutPreset {
  const ChartLayoutPreset({required this.indicators, this.kind, this.panel,
    this.scale, this.symbol});
  final ChartIndicatorPreferences indicators;
  final ChartKind? kind;
  final ChartPanelSettings? panel;
  final ChartScaleSettings? scale;
  final ChartSymbolSettings? symbol;
  bool get indicatorOnly => kind == null;

  Map<String, Object?> toJson() => {
    'indicators': indicators.encode(),
    if (!indicatorOnly) ...{
      'kind': kind!.name, 'panel': panel!.encode(),
      'scale': scale!.encode(), 'symbol': symbol!.encode(),
    },
  };

  static ChartLayoutPreset decode(Object? raw) {
    if (raw is! Map<String, dynamic> || raw['indicators'] is! String) {
      throw const FormatException('Invalid preset');
    }
    final indicators = ChartIndicatorPreferences.decode(raw['indicators'] as String);
    if (jsonEncode(jsonDecode(raw['indicators'] as String)) != indicators.encode()) {
      throw const FormatException('Invalid or unsupported indicator settings');
    }
    if (!raw.containsKey('kind')) {
      if (raw.length != 1) throw const FormatException('Unexpected preset fields');
      return ChartLayoutPreset(indicators: indicators);
    }
    final kind = ChartKind.values.where((k) => k.name == raw['kind']).firstOrNull;
    if (kind == null || !kind.implemented || kind == ChartKind.range ||
        raw['panel'] is! String || raw['scale'] is! String || raw['symbol'] is! String) {
      throw const FormatException('Unsupported layout');
    }
    final panel = ChartPanelSettings.decode(raw['panel'] as String);
    final scale = ChartScaleSettings.decode(raw['scale'] as String);
    final symbol = ChartSymbolSettings.decode(raw['symbol'] as String);
    if (panel.encode() != raw['panel'] || scale.encode() != raw['scale'] ||
        symbol.encode() != raw['symbol']) throw const FormatException('Invalid settings');
    return ChartLayoutPreset(indicators: indicators, kind: kind,
      panel: panel, scale: scale, symbol: symbol);
  }
}

class ChartLayoutLibrary {
  ChartLayoutLibrary([Map<String, ChartLayoutPreset> items = const {}])
    : items = Map.unmodifiable(items);
  final Map<String, ChartLayoutPreset> items;
  static const maxItems = 30;
  static const storageKey = 'tradelab-presentation-presets-v1';

  static bool validName(String name) => name.trim().isNotEmpty &&
    name.trim().length <= 48 && !name.contains(RegExp(r'[\x00-\x1f\x7f]'));

  ChartLayoutLibrary put(String name, ChartLayoutPreset preset, {bool replace = false}) {
    name = name.trim();
    if (!validName(name) || items.containsKey(name) && !replace ||
        !items.containsKey(name) && items.length >= maxItems) {
      throw const FormatException('Invalid or duplicate preset name');
    }
    // Round-trip validation before a write can replace another preset.
    ChartLayoutPreset.decode(preset.toJson());
    return ChartLayoutLibrary({...items, name: preset});
  }

  ChartLayoutLibrary remove(String name) => ChartLayoutLibrary(
    Map<String, ChartLayoutPreset>.of(items)..remove(name));

  ChartLayoutLibrary rename(String old, String name) {
    final preset = items[old];
    if (preset == null) throw const FormatException('Unknown preset');
    if (old == name.trim()) return this;
    return remove(old).put(name, preset);
  }

  String encode() => jsonEncode({'version': 1, 'items': {
    for (final entry in items.entries) entry.key: entry.value.toJson(),
  }});

  static ChartLayoutLibrary decode(String? encoded) {
    if (encoded == null) return ChartLayoutLibrary();
    final raw = jsonDecode(encoded);
    if (raw is! Map<String, dynamic> || raw['version'] != 1 ||
        raw['items'] is! Map<String, dynamic>) throw const FormatException('Invalid library');
    final entries = raw['items'] as Map<String, dynamic>;
    if (entries.length > maxItems) throw const FormatException('Too many presets');
    final result = <String, ChartLayoutPreset>{};
    for (final entry in entries.entries) {
      if (!validName(entry.key) || entry.key != entry.key.trim()) {
        throw const FormatException('Invalid preset name');
      }
      result[entry.key] = ChartLayoutPreset.decode(entry.value);
    }
    return ChartLayoutLibrary(result);
  }
}
