import 'dart:convert';

/// Only provider-supported time intervals can be selected or saved.
abstract final class ChartNavigation {
  static const frames = ['1m', '3m', '5m', '15m', '30m', '1h', '4h', '1D', '1W', '1M'];
  static const defaults = ['1m', '5m', '15m', '1h', '1D'];

  static List<String> decodeFavorites(String? raw) {
    if (raw == null) return List.of(defaults);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return List.of(defaults);
      return frames.where(decoded.contains).toList();
    } catch (_) {
      return List.of(defaults);
    }
  }

  static String encodeFavorites(Iterable<String> favorites) =>
      jsonEncode(frames.where(favorites.contains).toList());

  static DateTime utcDay(int ms) {
    final date = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return DateTime.utc(date.year, date.month, date.day);
  }

  /// First real candle on the requested UTC date, from the visible
  /// causal prefix only. Market holidays and gaps return no result.
  /// No nearest-day substitution, fabricated timestamp or future access.
  static int? firstOnDay(List<int> times, int revealedCount, DateTime day) {
    final count = revealedCount.clamp(0, times.length).toInt();
    if (count == 0) return null;
    final start = DateTime.utc(day.year, day.month, day.day);
    final lower = start.millisecondsSinceEpoch;
    final upper = start.add(const Duration(days: 1)).millisecondsSinceEpoch;
    var lo = 0, hi = count;
    while (lo < hi) {
      final mid = lo + (hi - lo) ~/ 2;
      if (times[mid] < lower) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < count && times[lo] < upper && times[lo] > 0 ? lo : null;
  }
}
