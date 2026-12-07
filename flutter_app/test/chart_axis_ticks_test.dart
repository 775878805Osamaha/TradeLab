import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_axis_ticks.dart';
import 'package:tradelab_flutter/chart/chart_time_gap.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';

void main() {
  test('time gap markers follow source timestamps and the revealed Replay edge', () {
    const live = [60000, 120000, 720000, 780000];
    const viewport = ChartViewport(barWidth: 20, rightMarginBars: 0);
    final marks = ChartTimeGap.visible(timestamps: live, viewport: viewport,
      width: 120, candleCount: 4, timeframe: '1m', rangeMode: false);
    expect(marks, [(index: 2, x: 80.0, elapsedMs: 600000)]);
    expect(ChartTimeGap.visible(timestamps: live, viewport: viewport,
      width: 120, candleCount: 2, timeframe: '1m', rangeMode: false), isEmpty);
    expect(ChartTimeGap.visible(timestamps: live, viewport: viewport,
      width: 120, candleCount: 4, timeframe: '1m', rangeMode: true), isEmpty);
    expect(ChartTimeGap.visible(timestamps: live, viewport: viewport,
      width: 120, candleCount: 4, timeframe: '1D', rangeMode: false), isEmpty);
    expect(ChartTimeGap.visible(timestamps: live, viewport: viewport,
      width: 120, candleCount: 4, timeframe: '3m', rangeMode: false).single.index, 2);
  });

  test('XAUUSD-like price ranges get legible 4-dollar marks', () {
    expect(ChartAxisTicks.interval(4020, 4072), 4);
    expect(ChartAxisTicks.ticks(4020, 4072).toList(),
        [4020, 4024, 4028, 4032, 4036, 4040, 4044,
         4048, 4052, 4056, 4060, 4064, 4068, 4072]);
    expect(ChartAxisTicks.decimals(4), 2);
  });

  test('forex and crypto prices retain appropriate precision', () {
    expect(ChartAxisTicks.interval(1.0710, 1.0770), .0005);
    expect(ChartAxisTicks.decimals(.0005), 5);
    expect(ChartAxisTicks.interval(50000, 51200), 100);
  });

  test('axis density adapts to actual pane height and text size', () {
    expect(ChartAxisTicks.intervalsForHeight(600, 12), 17);
    expect(ChartAxisTicks.intervalsForHeight(200, 12), 5);
    expect(ChartAxisTicks.intervalsForHeight(200, 24), 3);
    expect(ChartAxisTicks.intervalsForHeight(20, 24), 2);
    expect(ChartAxisTicks.intervalsForHeight(double.infinity, 12), 2);
    final compact = ChartAxisTicks.ticks(4020, 4072, desiredIntervals: 5).length;
    final tall = ChartAxisTicks.ticks(4020, 4072, desiredIntervals: 17).length;
    expect(tall, greaterThan(compact));
  });

  test('compact mobile ticks avoid crowded labels on short price panes',(){
    expect(ChartAxisTicks.mobileIntervals(440,10),10);
    expect(ChartAxisTicks.mobileIntervals(200,10),4);
    expect(ChartAxisTicks.mobileIntervals(200,24),2);
    expect(ChartAxisTicks.mobileIntervals(double.nan,10),2);
    expect(ChartAxisTicks.mobileIntervals(600,12),lessThan(ChartAxisTicks.intervalsForHeight(600,12)));
  });
  test('extreme or invalid tick inputs cannot throw or loop', () {
    expect(ChartAxisTicks.interval(0, 1, desiredIntervals: 0), greaterThan(0));
    expect(ChartAxisTicks.ticks(-double.maxFinite, double.maxFinite).length,
      lessThanOrEqualTo(100));
    expect(ChartAxisTicks.ticks(0, double.minPositive).length,
      lessThanOrEqualTo(100));
  });

  test('invalid price ranges cannot loop forever', () {
    expect(ChartAxisTicks.ticks(20, 19).toList(), isEmpty);
    expect(ChartAxisTicks.interval(20, 20), 1);
  });
}
