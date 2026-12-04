import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_historical_time_zone.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';

void main() {
  test('compact footer follows the visible historical UTC offset', () {
    final times=[DateTime.utc(2026,1,15).millisecondsSinceEpoch,
      DateTime.utc(2026,7,15).millisecondsSinceEpoch];
    String label(ChartTimeZone zone,int i)=>
      ChartHistoricalTimeZone.compactLabelAtVisibleBar(
        zone:zone,timestampsUtcMs:times,lastVisibleIndex:i);
    expect(label(ChartTimeZone.newYork,0),'UTC-5');
    expect(label(ChartTimeZone.newYork,1),'UTC-4');
    expect(label(ChartTimeZone.utc,0),'UTC');
    expect(()=>label(ChartTimeZone.utc,2),throwsRangeError);
  });

  test('Replay date label follows visible candle across New York DST', () {
    final winter = DateTime.utc(2026, 1, 15).millisecondsSinceEpoch;
    final summer = DateTime.utc(2026, 7, 15).millisecondsSinceEpoch;
    final timeline = [winter, summer];

    expect(ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.newYork,
      timestampsUtcMs: timeline,
      lastVisibleIndex: 0), 'نيويورك (UTC-5)',
      reason: 'Future summer timestamps must not influence a January replay');
    expect(ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.newYork,
      timestampsUtcMs: timeline,
      lastVisibleIndex: 1), 'نيويورك (UTC-4)');
    expect(ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.utc,
      timestampsUtcMs: timeline,
      lastVisibleIndex: 0), 'UTC');
    expect(ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.device,
      timestampsUtcMs: timeline,
      lastVisibleIndex: 1), 'توقيت الجهاز');
  });

  test('Replay timezone source refuses future or invalid market indices', () {
    final winter = DateTime.utc(2026, 1, 15).millisecondsSinceEpoch;
    expect(() => ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.newYork,
      timestampsUtcMs: [winter],
      lastVisibleIndex: 1), throwsRangeError);
    expect(() => ChartHistoricalTimeZone.labelAtVisibleBar(
      zone: ChartTimeZone.newYork,
      timestampsUtcMs: [0],
      lastVisibleIndex: 0), throwsArgumentError);
  });
}
