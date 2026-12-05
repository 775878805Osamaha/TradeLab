import '../data/market_api.dart';

/// Returns only timestamps observed in every source. No forward filling,
/// interpolation or replacement of missing sessions with synthetic prices.
class ChartComparison {
  ChartComparison._(this.timestamps, this.values, this._closes);
  final List<int> timestamps;
  final Map<String, List<double>> values;
  final Map<String, List<double>> _closes;

  static ChartComparison align(Map<String, List<MarketBar>> series) {
    if (series.length < 2) return ChartComparison._([], {}, {});
    final maps = <String, Map<int, double>>{};
    for (final entry in series.entries) {
      final prices = <int, double>{};
      for (final bar in entry.value) {
        if (bar.timestamp <= 0 || !bar.candle.close.isFinite ||
            bar.candle.close <= 0 || prices.containsKey(bar.timestamp)) {
          throw ArgumentError('Invalid or duplicate source candle');
        }
        prices[bar.timestamp] = bar.candle.close;
      }
      maps[entry.key] = prices;
    }
    final common = maps.values.first.keys.where((t) =>
        maps.values.every((m) => m.containsKey(t))).toList()..sort();
    if (common.isEmpty) return ChartComparison._([], {}, {});
    final out = <String, List<double>>{};
    final closes = <String, List<double>>{};
    for (final entry in maps.entries) {
      final initial = entry.value[common.first]!;
      final raw = common.map((t) => entry.value[t]!).toList(growable: false);
      final values = raw.map((p) => (p / initial - 1) * 100).toList();
      closes[entry.key] = List.unmodifiable(raw);
      if (values.any((v) => !v.isFinite)) throw ArgumentError('Invalid normalized price');
      out[entry.key] = List.unmodifiable(values);
    }
    return ChartComparison._(List.unmodifiable(common), Map.unmodifiable(out),
      Map.unmodifiable(closes));
  }

  /// Normalize again at the first sample of the visible comparison window.
  double relative(String symbol, int index, int origin) {
    final series = _closes[symbol]!;
    return (series[index] / series[origin] - 1) * 100;
  }

  int closestIndex(double fraction, int start, int end) {
    if (timestamps.isEmpty || !fraction.isFinite) return -1;
    return (start + (end - start) * fraction.clamp(0.0, 1.0)).round()
      .clamp(start, end).toInt();
  }
}
