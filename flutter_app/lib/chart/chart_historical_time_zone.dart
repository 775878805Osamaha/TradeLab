import 'chart_symbol_settings.dart';

/// Timezone badges follow the timestamp of the rightmost VISIBLE candle.
/// Using the device's current date for historical Replay makes New York
/// display EDT/EST incorrectly on the other side of a DST boundary.
class ChartHistoricalTimeZone {
  const ChartHistoricalTimeZone._();

  /// Compact UTC-offset label for the price-ruler footer. The full zone
  /// name remains in settings; no time-grid columns are sacrificed.
  static String compactLabelAtVisibleBar({
    required ChartTimeZone zone,
    required List<int> timestampsUtcMs,
    required int lastVisibleIndex,
  }) {
    // Reuse the same strict visible-source validation as the full label.
    labelAtVisibleBar(zone: zone, timestampsUtcMs: timestampsUtcMs,
      lastVisibleIndex: lastVisibleIndex);
    final utc = DateTime.fromMillisecondsSinceEpoch(
      timestampsUtcMs[lastVisibleIndex], isUtc: true);
    final offset = switch (zone) {
      ChartTimeZone.newYork => ChartTimeZone.newYorkOffset(utc),
      ChartTimeZone.utc => Duration.zero,
      ChartTimeZone.device => utc.toLocal().timeZoneOffset,
    };
    final minutes = offset.inMinutes;
    if (minutes == 0) return 'UTC';
    final absolute = minutes.abs();
    final sign = minutes < 0 ? '-' : '+';
    final hours = absolute ~/ 60;
    final remainder = absolute % 60;
    return 'UTC$sign$hours${remainder == 0 ? '' : ':${remainder.toString().padLeft(2, '0')}'}';
  }

  static String labelAtVisibleBar({
    required ChartTimeZone zone,
    required List<int> timestampsUtcMs,
    required int lastVisibleIndex,
  }) {
    if (lastVisibleIndex < 0 || lastVisibleIndex >= timestampsUtcMs.length) {
      throw RangeError.index(lastVisibleIndex, timestampsUtcMs);
    }
    final timestamp = timestampsUtcMs[lastVisibleIndex];
    if (timestamp <= 0) {
      throw ArgumentError.value(timestamp, 'timestamp',
          'Cannot label unverified market time');
    }
    return zone.labelAt(DateTime.fromMillisecondsSinceEpoch(
      timestamp, isUtc: true));
  }
}
