/// Calendar-aware closed-bar boundaries for cTrader Trendbars.
///
/// The gateway returns broker-verified OHLC but may include the active bar.
/// Never expose a still-forming daily, weekly or monthly bar to chart Replay.
/// Boundary times use UTC, the same clock used by cTrader timestamps.
class CTraderClosedBarCutoff {
  const CTraderClosedBarCutoff._();

  static int? intradayMinutes(String timeframe) => switch (timeframe) {
      '1m' => 1,
      '2m' => 2,
      '3m' => 3,
      '4m' => 4,
      '5m' => 5,
      '10m' => 10,
      '15m' => 15,
      '30m' => 30,
      '1h' => 60,
      '4h' => 240,
      '12h' => 720,
      _ => null,
    };
  static int latestAllowedOpenMs(String timeframe, DateTime now) {
    final utc = now.toUtc();
    final minutes = intradayMinutes(timeframe);
    final int activeOpenMs;
    if (minutes != null) {
      final intervalMs = minutes * Duration.millisecondsPerMinute;
      activeOpenMs =
          (utc.millisecondsSinceEpoch ~/ intervalMs) * intervalMs;
    } else {
      final midnight = DateTime.utc(utc.year, utc.month, utc.day);
      final activeOpen = switch (timeframe) {
        '1D' => midnight,
        '1W' => midnight.subtract(
            Duration(days: midnight.weekday - DateTime.monday)),
        '1M' => DateTime.utc(utc.year, utc.month),
        _ => throw ArgumentError.value(timeframe, 'timeframe',
            'Unsupported cTrader timeframe'),
      };
      activeOpenMs = activeOpen.millisecondsSinceEpoch;
    }
    // Open timestamps are inclusive. One millisecond before the active
    // interval starts excludes that bar regardless of provider pagination.
    return activeOpenMs - 1;
  }

  /// Conservative request cutoff for calendar bars.
  ///
  /// cTrader's trendbar timestamps denote the NOMINAL open, which may differ
  /// from a UTC calendar boundary (forex D1 may start at 17:00 New York).
  /// Exclude the current period even when its nominal open belongs to the
  /// preceding UTC day/week/month. The guard may withhold a just-closed
  /// bar briefly; this is preferable to exposing a forming candle in Replay.
  ///
  /// The maximum offset depends on broker/symbol conventions: a fully
  /// authoritative solution would use source-provided closed-bar metadata.
  static int conservativeLatestAllowedOpenMs(
      String timeframe, DateTime now) {
    final utc = now.toUtc();
    final midnight = DateTime.utc(utc.year, utc.month, utc.day);
    final calendarStart = switch (timeframe) {
      '1D' => midnight.subtract(const Duration(days: 1)),
      '1W' => midnight
          .subtract(Duration(days: utc.weekday - DateTime.monday))
          .subtract(const Duration(days: 2)),
      '1M' => DateTime.utc(utc.year, utc.month)
          .subtract(const Duration(days: 3)),
      _ => null,
    };
    if (calendarStart == null) {
      return latestAllowedOpenMs(timeframe, utc);
    }
    return calendarStart.millisecondsSinceEpoch - 1;
  }
}
