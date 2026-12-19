import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../chart/chart_series_renderer.dart';
import '../chart/chart_type_sheet.dart';
import 'preview34_closed_candles.dart' show preview34Timeframes;

/// Only regular price presentations. Trade-derived panels have their own
/// source receipt and cannot be serialized as a regular chart.
const preview34PriceStyles = <ChartKind>[
  ChartKind.bars,
  ChartKind.candles,
  ChartKind.hollowCandles,
  ChartKind.line,
  ChartKind.markedLine,
  ChartKind.steppedLine,
  ChartKind.area,
  ChartKind.hlcArea,
  ChartKind.baseline,
  ChartKind.columns,
  ChartKind.highLow,
  ChartKind.heikinAshi,
];

typedef Preview34SavedStyle = ({
  ChartKind kind,
  int baselinePercent,
  ChartPriceInput input,
});

abstract final class Preview34ChartStyles {
  static const limit = 16;
  static final _spot = RegExp(r'^[A-Z0-9]{1,16}USDT$');

  static String scope(String symbol, String interval) {
    if (!_spot.hasMatch(symbol) || !preview34Timeframes.containsKey(interval)) {
      throw const FormatException('Unsupported style scope');
    }
    return '$symbol:$interval';
  }

  static Map<String, Preview34SavedStyle> decode(String? raw) {
    if (raw == null) return {};
    if (raw.length > 4096)
      throw const FormatException('Style memory exceeds limit');
    final wire = jsonDecode(raw);
    if (wire is! Map<String, dynamic> ||
        wire.length != 2 ||
        wire['version'] is! int ||
        wire['version'] != 1 ||
        wire['styles'] is! Map<String, dynamic>) {
      throw const FormatException('Malformed style memory');
    }
    final data = wire['styles'] as Map<String, dynamic>;
    if (data.length > limit) throw const FormatException('Too many styles');
    final result = <String, Preview34SavedStyle>{};
    for (final entry in data.entries) {
      final key = entry.key.split(':');
      final row = entry.value;
      if (key.length != 2 ||
          scope(key[0], key[1]) != entry.key ||
          row is! Map<String, dynamic> ||
          row.length != 3) {
        throw const FormatException('Malformed style record');
      }
      final kind =
          preview34PriceStyles.where((k) => k.name == row['kind']).firstOrNull;
      final input = ChartPriceInput.values
          .where((i) => i.name == row['input'])
          .firstOrNull;
      final percent = row['baselinePercent'];
      if (kind == null ||
          input == null ||
          percent is! int ||
          percent < 0 ||
          percent > 100 ||
          (!ChartSeriesRenderer.allowsPriceInput(kind) &&
              input != ChartPriceInput.close)) {
        throw const FormatException('Invalid chart style fields');
      }
      result[entry.key] = (kind: kind, input: input, baselinePercent: percent);
    }
    return result;
  }

  static String saving(
      String? raw, String symbol, String interval, Preview34SavedStyle style) {
    final key = scope(symbol, interval);
    final records = decode(raw)..remove(key);
    records[key] = style;
    if (records.length > limit) records.remove(records.keys.first);
    final result = jsonEncode({
      'version': 1,
      'styles': {
        for (final row in records.entries)
          row.key: {
            'kind': row.value.kind.name,
            'input': row.value.input.name,
            'baselinePercent': row.value.baselinePercent,
          },
      },
    });
    decode(result); // Reject all invalid writes even when called outside UI.
    return result;
  }
}

class Preview34ChartStyleStore {
  const Preview34ChartStyleStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'tradelab-preview-chart-spot-appearance-v1';
  static Future<void> _tail = Future<void>.value();

  Future<Preview34SavedStyle?> read(String symbol, String interval) async {
    await _tail;
    final key = Preview34ChartStyles.scope(symbol, interval);
    return Preview34ChartStyles.decode(await _storage.read(key: _key))[key];
  }

  Future<bool> save(String symbol, String interval, Preview34SavedStyle style,
      bool Function() owns) {
    Future<bool> write() async {
      if (!owns()) return false;
      final raw = await _storage.read(key: _key);
      if (!owns()) return false;
      final updated = Preview34ChartStyles.saving(raw, symbol, interval, style);
      if (!owns()) return false;
      if (updated != raw) await _storage.write(key: _key, value: updated);
      return true;
    }

    final next = _tail.then((_) => write());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }
}
