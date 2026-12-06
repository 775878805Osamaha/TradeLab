import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_navigation.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';

void main() {
  int stamp(int day, [int hour = 0]) =>
      DateTime.utc(2026, 1, day, hour).millisecondsSinceEpoch;

  test('favorites are validated, ordered and persist an empty selection', () {
    expect(ChartNavigation.decodeFavorites(null), ChartNavigation.defaults);
    expect(ChartNavigation.decodeFavorites('invalid'), ChartNavigation.defaults);
    expect(ChartNavigation.decodeFavorites('["1D","bogus","1m","1D"]'), ['1m','1D']);
    expect(ChartNavigation.decodeFavorites(ChartNavigation.encodeFavorites([])), isEmpty);
  });

  test('date navigation returns first authentic candle, not nearest session', () {
    final timestamps = [stamp(1, 9), stamp(1, 10), stamp(3, 8), stamp(4)];
    expect(ChartNavigation.firstOnDay(timestamps, 4, DateTime(2026,1,1)), 0);
    expect(ChartNavigation.firstOnDay(timestamps, 4, DateTime(2026,1,2)), isNull);
    expect(ChartNavigation.firstOnDay(timestamps, 4, DateTime(2026,1,3)), 2);
    expect(ChartNavigation.firstOnDay(timestamps, 4, DateTime(2026,1,5)), isNull);
  });

  test('fit confirmed interval respects visible edges and zoom limits',(){
    const v=ChartViewport(barWidth:10,rightMarginBars:8);
    for(final interval in [(20,40),(0,15),(85,99)]){
      final next=v.fitRange(first:interval.$1,last:interval.$2,plotWidth:320,candleCount:100);
      expect(next,isNotNull);
      final left=next!.chartX(index:interval.$1,candleCount:100,plotWidth:320)-next.barWidth/2;
      final right=next.chartX(index:interval.$2,candleCount:100,plotWidth:320)+next.barWidth/2;
      expect(left,greaterThanOrEqualTo(-1e-7));
      expect(right,lessThanOrEqualTo(320+1e-7));
    }
    expect(v.fitRange(first:0,last:99,plotWidth:320,candleCount:100),isNull);
    expect(v.fitRange(first:20,last:60,plotWidth:320,candleCount:40),isNull);
    expect(v.fitRange(first:0,last:10,plotWidth:double.nan,candleCount:100),isNull);
  });

  test('date search cannot access hidden Replay candles', () {
    final timestamps = [stamp(1), stamp(2), stamp(3)];
    expect(ChartNavigation.firstOnDay(timestamps, 2, DateTime(2026,1,3)), isNull);
    expect(ChartNavigation.firstOnDay(timestamps, 0, DateTime(2026,1,1)), isNull);
    expect(ChartNavigation.firstOnDay(timestamps, 20, DateTime(2026,1,3)), 2);
  });
}
