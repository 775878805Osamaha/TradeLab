import 'dart:convert';
import 'dart:math' as math;

/// Only provider-supported time intervals can be selected or saved.
abstract final class ChartNavigation {
  static const frames = ['1m', '3m', '5m', '15m', '30m', '1h', '4h', '1D', '1W', '1M'];
  static const cTraderFrames = [
    '1m', '2m', '3m', '4m', '5m', '10m', '15m', '30m',
    '1h', '4h', '12h', '1D', '1W', '1M',
  ];
  static List<String> availableFrames({required bool cTrader}) =>
      cTrader ? cTraderFrames : frames;

  static String frameForSource(String frame, {required bool cTrader}) =>
      availableFrames(cTrader: cTrader).contains(frame) ? frame : '1m';
  static const defaults = ['1m', '5m', '15m', '1h', '1D'];

  static List<String> decodeFavorites(String? raw) {
    if (raw == null) return List.of(defaults);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return List.of(defaults);
      return cTraderFrames.where(decoded.contains).toList();
    } catch (_) {
      return List.of(defaults);
    }
  }

  static String encodeFavorites(Iterable<String> favorites) =>
      jsonEncode(cTraderFrames.where(favorites.contains).toList());

  static DateTime utcDay(int ms) {
    final date = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return DateTime.utc(date.year, date.month, date.day);
  }

  /// Parse an explicit UTC timestamp, rejecting normalized overflow dates.
  static DateTime? parseUtcMinute(String input) {
    const arabic = '٠١٢٣٤٥٦٧٨٩', persian = '۰۱۲۳۴۵۶۷۸۹';
    final value = input.trim().replaceAllMapped(RegExp('[٠-٩۰-۹]'), (m) {
      final digit = m[0]!;
      final i = arabic.indexOf(digit);
      return (i < 0 ? persian.indexOf(digit) : i).toString();
    });
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$')
        .firstMatch(value);
    if (match == null) return null;
    final parts = [for (var i = 1; i <= 5; i++) int.parse(match[i]!)];
    final date = DateTime.utc(parts[0], parts[1], parts[2], parts[3], parts[4]);
    return date.year == parts[0] && date.month == parts[1] &&
      date.day == parts[2] && date.hour == parts[3] && date.minute == parts[4]
      ? date : null;
  }

  /// Only confirmed candles are eligible. Keep one closed source bar
  /// beyond the new start, and restrict reselecting to the revealed prefix.
  static int replayStartCount({required List<int> timestamps,
      required int closedCount, required int candleCount, int? revealedCount}) {
    final count = math.min(
      math.min(timestamps.length, candleCount),
      math.min(closedCount - 1, revealedCount ?? closedCount),
    );
    return count > 0 && timestamps.first > 0 && timestamps[count - 1] > 0
      ? count : 0;
  }

  /// Uniformly pick an earlier revealed Replay cutoff (a candle count).
  /// The lower limit protects practice entries and exits already recorded.
  static int? randomEarlierCutoff({
    required int visibleCount,
    required int earliestSafeCount,
    required math.Random random,
  }) {
    final first = math.max(1, earliestSafeCount);
    final choices = visibleCount - first;
    return choices <= 0 ? null : first + random.nextInt(choices);
  }

  /// The closest confirmed timestamp in the offered prefix, with ties
  /// resolved towards the earlier candle. No clamping outside that history.
  static int? nearestLoadedIndex(List<int> times, int offeredCount, DateTime requested) {
    final count = offeredCount.clamp(0, times.length).toInt();
    if (count == 0 || times.first <= 0 || times[count - 1] <= 0) return null;
    final target = requested.millisecondsSinceEpoch;
    final first = times.first;
    final last = times[count - 1];
    // The UI uses UTC minutes; support the minute containing a Range tick.
    if (target < first - first.remainder(60000) ||
        target >= last - last.remainder(60000) + 60000) return null;
    var lower = 0, upper = count;
    while (lower < upper) {
      final middle = lower + (upper - lower) ~/ 2;
      if (times[middle] < target) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    if (lower == 0) return 0;
    if (lower == count) return count - 1;
    return target - times[lower - 1] <= times[lower] - target ? lower - 1 : lower;
  }

  /// Choose the finest supported frame that fits the plot without changing
  /// candle geometry limits. History is still independently verified.
  static String? fittingIntradayFrame({
    required int spanMs, required int currentStepMs, required int capacity,
    required Map<String, int> allowedSteps,
  }) {
    if (spanMs <= 0 || currentStepMs <= 0 || capacity < 2) return null;
    final candidates = allowedSteps.entries.where((e) =>
        e.value >= currentStepMs && e.value <= spanMs &&
        (spanMs + e.value - 1) ~/ e.value <= capacity).toList()
      ..sort((a,b)=>a.value.compareTo(b.value));
    return candidates.isEmpty ? null : candidates.first.key;
  }

  /// Latest fully loaded window ending at the last confirmed candle's
  /// nominal close. Search only confirmed opens; a market closure can
  /// remain empty in the domain and a truncated history is never fitted.
  /// Continuous markets also need every interval inside the selected window.
  static ({int first, int last})? recentLoadedWindow(List<int> times,
      int closedCount, {required int spanMs, required int stepMs,
      bool requireContinuous = false}) {
    final count = closedCount.clamp(0, times.length).toInt();
    if (count == 0 || stepMs <= 0 || spanMs < stepMs || times.first <= 0) {
      return null;
    }
    final last = times[count - 1];
    if (last < times.first) return null;
    final lower = last + stepMs - spanMs;
    if (lower < times.first) return null;
    var lo = 0, hi = count;
    while (lo < hi) {
      final mid = lo + (hi - lo) ~/ 2;
      if (times[mid] < lower) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo >= count) return null;
    if (requireContinuous) {
      // A non-aligned start excludes the candle overlapping the left edge.
      // Check that the first included open is the expected aligned open,
      // then prove adjacency through the last closed candle.
      final expectedCount = spanMs ~/ stepMs;
      if (count - lo != expectedCount) return null;
      for (var i = lo + 1; i < count; i++) {
        if (times[i] - times[i - 1] != stepMs) return null;
      }
    }
    return (first: lo, last: count - 1);
  }

  /// Both bounds are inclusive by UTC minute. Do not use hidden Replay
  /// candles, and do not silently display a truncated out-of-history range.
  static ({int first, int last})? withinMinutes(List<int> times,
      int revealedCount, DateTime start, DateTime end) {
    final count = revealedCount.clamp(0, times.length).toInt();
    final lower = start.millisecondsSinceEpoch;
    final upper = end.millisecondsSinceEpoch + 59999;
    if (count == 0 || times.first <= 0 || lower > end.millisecondsSinceEpoch ||
        lower < times.first - times.first.remainder(60000) ||
        end.millisecondsSinceEpoch > times[count - 1]) return null;
    int boundary(int value) {
      var lo = 0, hi = count;
      while (lo < hi) {
        final mid = lo + (hi - lo) ~/ 2;
        if (times[mid] < value) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return lo;
    }
    final first = boundary(lower), endExclusive = boundary(upper + 1);
    return first < endExclusive ? (first: first, last: endExclusive - 1) : null;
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
