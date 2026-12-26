import 'dart:convert';
import '../data/secure_record_queue.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_closed_candles.dart' show preview34Timeframes;

/// A single bounded, device-local preference. Only public Binance Spot
/// symbols and admitted interval identifiers are stored; never market data.
abstract final class Preview34ChartIntervalMemory {
  static const limit = 16;
  static final _symbol = RegExp(r'^[A-Z0-9]{2,24}$');

  static Map<String, String> decode(String? raw) {
    if (raw == null) return {};
    if (raw.length > 1024) throw const FormatException('Interval memory size');
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> || data.length != 2 ||
        data['version'] is! int || data['version'] != 1 ||
        data['frames'] is! Map<String, dynamic>) {
      throw const FormatException('Interval memory shape');
    }
    final frames = data['frames'] as Map<String, dynamic>;
    if (frames.length > limit || frames.entries.any((entry) =>
        !_symbol.hasMatch(entry.key) || entry.value is! String ||
        !preview34Timeframes.containsKey(entry.value))) {
      throw const FormatException('Interval memory entry');
    }
    return Map<String, String>.from(frames);
  }

  static String updated(String? previous, String symbol, String interval) {
    if (!_symbol.hasMatch(symbol) || !preview34Timeframes.containsKey(interval)) {
      throw const FormatException('Interval memory entry');
    }
    final frames = decode(previous);
    frames.remove(symbol);
    frames[symbol] = interval;
    if (frames.length > limit) frames.remove(frames.keys.first);
    return jsonEncode({'version': 1, 'frames': frames});
  }
}

class Preview34ChartIntervalStore {
  const Preview34ChartIntervalStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'tradelab-preview-chart-spot-intervals-v1';


  Future<String?> read() => SecureRecordQueue.run(_key, () => _storage.read(key: _key));

  /// Serializes read/modify/write across independently mounted chart screens.
  Future<void> remember(String symbol, String interval, bool Function() owns) {
    Future<void> write() async {
      if (!owns()) return;
      String? raw = await _storage.read(key: _key);
      if (!owns()) return;
      final updated = Preview34ChartIntervalMemory.updated(raw, symbol, interval);
      if (updated != raw && owns()) await _storage.write(key: _key, value: updated);
    }
    return SecureRecordQueue.run(_key, write);
  }
}
