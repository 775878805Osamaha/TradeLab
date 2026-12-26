import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_navigation.dart';
import 'package:tradelab_flutter/chart/chart_timeframe_sheet.dart';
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

  testWidgets('broker-only favorite is visible and selectable only for cTrader',
      (tester) async {
    final favorites = ChartNavigation.decodeFavorites(
        ChartNavigation.encodeFavorites(['12h', '1m', '10m', '4m', '2m']));
    expect(favorites, ['1m', '2m', '4m', '10m', '12h']);
    expect(ChartNavigation.availableFrames(cTrader: true), hasLength(14));
    expect(ChartNavigation.frameForSource('12h', cTrader: false), '1m');
    expect(ChartNavigation.frameForSource('5m', cTrader: false), '5m');
    String? selected;
    Future<void> mount(bool cTrader) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: ChartTimeframeSheet(
              selected: '1m',
              favorites: favorites,
              availableFrames: ChartNavigation.availableFrames(cTrader: cTrader),
              onFavorite: (_) {},
              onSelect: (frame) => selected = frame,
            ),
          ),
        ));
    await mount(true);
    final chip = find.byKey(const Key('favorite-timeframe-12h'));
    await tester.tap(chip);
    expect(selected, '12h');
    await mount(false);
    expect(chip, findsNothing);
    expect(find.byKey(const Key('timeframe-option-2m')), findsNothing);
    expect(find.byKey(const Key('timeframe-option-1m')), findsOneWidget);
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

  test('strict UTC minute entry supports Arabic digits and rejects overflow', () {
    expect(ChartNavigation.parseUtcMinute('٢٠٢٦-٠١-٠١ ١٢:٣٠'),
      DateTime.utc(2026,1,1,12,30));
    expect(ChartNavigation.parseUtcMinute('2026-02-30 12:00'), isNull);
    expect(ChartNavigation.parseUtcMinute('2026-01-01 24:00'), isNull);
    expect(ChartNavigation.parseUtcMinute('2026-01-01 12:60'), isNull);
  });

  test('automatic time range picks the finest larger supported frame that fits', () {
    const minute = 60000;
    const steps = {'1m': minute, '5m': 5*minute, '15m': 15*minute,
      '30m': 30*minute, '1h': 60*minute, '4h': 240*minute};
    String? fit(int span,int step,int capacity) => ChartNavigation.fittingIntradayFrame(
      spanMs:span*minute,currentStepMs:step*minute,capacity:capacity,allowedSteps:steps);
    expect(fit(24*60,1,51),'30m');
    expect(fit(24*60,1,47),'1h');
    expect(fit(24*60,60,70),'1h');
    expect(fit(5*24*60,1,30),'4h');
    expect(fit(5*24*60,1,20),isNull);
  });
  test('quick range uses last closed candle and never fills gaps or truncates history', () {
    final start = stamp(1, 12);
    final times = [for (final m in [0,3,6,15,18,21,24,27,30]) start+m*60000];
    ({int first,int last})? recent(int closed,int minutes) =>
      ChartNavigation.recentLoadedWindow(times,closed,
        spanMs:minutes*60000,stepMs:180000);
    expect(recent(6,18),(first:2,last:5)); // exact window start is 12:06
    expect(recent(6,15),(first:3,last:5)); // no fabricated 12:09 slot
    expect(recent(6,30),isNull); // no full coverage yet
    expect(recent(9,30),(first:1,last:8));
    expect(recent(9,3),(first:8,last:8));
    expect(recent(9,2),isNull);
  });

  test('continuous quick range rejects missing or repeated intervals only inside the window', () {
    final start = stamp(1, 12);
    ({int first, int last})? range(List<int> minutes, int closed, int span) =>
      ChartNavigation.recentLoadedWindow(
        [for (final minute in minutes) start + minute * 60000], closed,
        spanMs: span * 60000, stepMs: 180000, requireContinuous: true);
    expect(range([0, 3, 6, 12, 15, 18], 6, 18), isNull); // Missing 12:09.
    expect(range([0, 3, 6, 12, 15, 18], 6, 9), (first: 3, last: 5));
    expect(range([0, 3, 6, 12, 15, 18], 6, 12), isNull); // Missing start.
    expect(range([0, 3, 6, 6, 12, 15], 6, 18), isNull); // Duplicate masks a gap.
    expect(range([0, 3, 6, 9, 12, 17], 5, 10), (first: 2, last: 4));
    expect(range([0, 3, 6, 9, 12, 17], 6, 10), isNull); // Unaligned last open.
  });

  test('custom UTC range includes endpoints, but not hidden Replay or missing history', () {
    DateTime t(int minute) => DateTime.utc(2026,1,1,12,minute);
    final values = [t(1).millisecondsSinceEpoch + 1500,
      t(3).millisecondsSinceEpoch, t(5).millisecondsSinceEpoch, t(8).millisecondsSinceEpoch];
    expect(ChartNavigation.withinMinutes(values, 4, t(1), t(5)), (first:0,last:2));
    expect(ChartNavigation.withinMinutes(values, 3, t(1), t(8)), isNull);
    expect(ChartNavigation.withinMinutes(values, 4, t(4), t(4)), isNull);
    expect(ChartNavigation.withinMinutes(values, 4, t(0), t(3)), isNull);
    expect(ChartNavigation.withinMinutes(values, 4, t(8), t(3)), isNull);
  });

  test('random Replay cut excludes the current bar and protects practice events', () {
    final random = math.Random(34);
    int? pick(int visible, int minimum) => ChartNavigation.randomEarlierCutoff(
      visibleCount: visible, earliestSafeCount: minimum, random: random);
    expect(pick(0, 1), isNull);
    expect(pick(1, 1), isNull);
    expect(pick(10, 10), isNull);
    expect(pick(10, 11), isNull);
    expect(pick(10, 9), 9);
    final sampled = {for (var i = 0; i < 200; i++) pick(10, 6)};
    expect(sampled, {6, 7, 8, 9});
  });

  test('Replay start bounds exclude the last closed bar, forming bars, and unrevealed history', () {
    final opens = [for (var hour = 0; hour < 6; hour++) stamp(1, hour)];
    int count({int closed = 5, int bars = 6, int? revealed}) =>
      ChartNavigation.replayStartCount(timestamps: opens,
        candleCount: bars, closedCount: closed, revealedCount: revealed);
    expect(count(), 4);
    expect(count(revealed: 2), 2);
    expect(count(revealed: 6), 4);
    expect(count(bars: 3), 3);
    expect(count(closed: 1), 0);
    expect(count(closed: 0), 0);
  });

  test('nearest Replay time uses the visible prefix, earlier tie and real gaps', () {
    final timestamps = [stamp(1, 1), stamp(1, 3), stamp(1, 6), stamp(1, 8)];
    DateTime hour(int h, [int m = 0]) => DateTime.utc(2026,1,1,h,m);
    expect(ChartNavigation.nearestLoadedIndex(timestamps, 4, hour(2)), 0);
    expect(ChartNavigation.nearestLoadedIndex(timestamps, 3, hour(5)), 2);
    expect(ChartNavigation.nearestLoadedIndex(timestamps, 3, hour(8)), isNull);
    expect(ChartNavigation.nearestLoadedIndex(timestamps, 4, hour(0,30)), isNull);
    expect(ChartNavigation.nearestLoadedIndex(timestamps, 0, hour(1)), isNull);
  });

  test('date search cannot access hidden Replay candles', () {
    final timestamps = [stamp(1), stamp(2), stamp(3)];
    expect(ChartNavigation.firstOnDay(timestamps, 2, DateTime(2026,1,3)), isNull);
    expect(ChartNavigation.firstOnDay(timestamps, 0, DateTime(2026,1,1)), isNull);
    expect(ChartNavigation.firstOnDay(timestamps, 20, DateTime(2026,1,3)), 2);
  });
}
