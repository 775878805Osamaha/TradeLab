import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/range_bar_timeline.dart';

void main() {
  test('a quote jump makes one genuine bar tied to its source event', () {
    final ticks = [
      MarketTick(100, 100),
      MarketTick(101, 102.4),
      MarketTick(102, 102.8),
      MarketTick(103, 102),
    ];
    final timeline = RangeBarTimeline.build(ticks, 1);
    expect(timeline.bars, hasLength(2));
    expect(timeline.bars.first.close, 102.4);
    expect(timeline.endTickIndices, [1, 3]);
    expect(timeline.endTimestamps, [101, 103]);
    expect(timeline.visibleBarsThroughTick(-1), 0);
    expect(timeline.visibleBarsThroughTick(0), 0);
    expect(timeline.visibleBarsThroughTick(1), 1);
    expect(timeline.visibleBarsThroughTick(2), 1);
    expect(timeline.visibleBarsThroughTick(3), 2);
    expect(timeline.closedBarCount, 1);
    expect(timeline.visibleClosedBarsThroughTick(3), 1);
  });

  test('same-millisecond exact Forex boundaries preserve provider event order',
      () {
    final timeline = RangeBarTimeline.build(const [
      MarketTick(100, 1.10000),
      MarketTick(101, 1.10009),
      MarketTick(101, 1.10010),
      MarketTick(101, 1.10000),
    ], .0001);
    expect(timeline.endTickIndices, [2, 3]);
    expect(timeline.endTimestamps, [101, 101]);
    expect(timeline.visibleClosedBarsThroughTick(1), 0);
    expect(timeline.visibleClosedBarsThroughTick(2), 1);
    expect(timeline.visibleClosedBarsThroughTick(3), 2);
  });

  test('rejects unordered or unusable BID data', () {
    expect(
      () => RangeBarTimeline.build(const [
        MarketTick(101, 1.1001),
        MarketTick(100, 1.1),
      ], .0001),
      throwsA(isA<MarketDataException>()),
    );
    expect(
      () => RangeBarTimeline.build(const [MarketTick(100, double.nan)], .0001),
      throwsA(isA<MarketDataException>()),
    );
  });

  test('one authentic tick produces a forming bar but zero Replay bars', () {
    final timeline = RangeBarTimeline.build([MarketTick(100, 102)], 1);
    expect(timeline.bars, hasLength(1));
    expect(timeline.closedBarCount, 0);
    expect(timeline.visibleBarsThroughTick(0), 1);
    expect(timeline.visibleClosedBarsThroughTick(0), 0);
  });

  test('Replay cutoff remains at same source event when ticks prepend', () {
    final originalTicks = [
      MarketTick(100, 100),
      MarketTick(101, 102.4),
      MarketTick(102, 102.8),
      MarketTick(103, 102),
      MarketTick(104, 120), // Future jump must stay hidden.
    ];
    final original = RangeBarTimeline.build(originalTicks, 1);
    const visibleBars = 1;
    final lastVisibleTick = original.endTickIndices[visibleBars - 1];
    final prefix = [
      MarketTick(80, 98),
      MarketTick(81, 99),
      MarketTick(82, 100),
    ];
    final rebuilt = RangeBarTimeline.build([...prefix, ...originalTicks], 1);
    final safeVisible =
        rebuilt.visibleBarsThroughTick(prefix.length + lastVisibleTick);
    expect(safeVisible, greaterThan(0));
    expect(rebuilt.endTickIndices[safeVisible - 1],
        lessThanOrEqualTo(prefix.length + lastVisibleTick));
    if (safeVisible < rebuilt.bars.length) {
      expect(rebuilt.endTickIndices[safeVisible],
          greaterThan(prefix.length + lastVisibleTick));
    }
  });

  test('older data re-anchors a close without exposing a later one', () {
    final old = RangeBarTimeline.build(const [
      MarketTick(100, 100),
      MarketTick(101, 100.4),
      MarketTick(102, 101),
      MarketTick(103, 101.5),
    ], 1);
    expect(old.endTickIndices.first, 2);

    final rebuilt = RangeBarTimeline.build(const [
      MarketTick(90, 99.4),
      MarketTick(100, 100),
      MarketTick(101, 100.4),
      MarketTick(102, 101),
      MarketTick(103, 101.5),
    ], 1);
    final cutoff = 1 + old.endTickIndices.first;
    expect(rebuilt.endTickIndices, [2, 4]);
    expect(rebuilt.visibleClosedBarsThroughTick(cutoff), 1);
    expect(rebuilt.bars.first.close, 100.4);
  });

  test('large Range history builds on background isolate identically',
      () async {
    final ticks = List<MarketTick>.generate(
        6001,
        (index) => MarketTick(1700000000000 + index,
            1900 + (index % 17) * .13 + (index % 5) * .02));
    final synchronous = RangeBarTimeline.build(ticks, .5);
    final asyncResult = await RangeBarTimeline.buildAsync(ticks, .5);
    expect(asyncResult.endTickIndices, synchronous.endTickIndices);
    expect(asyncResult.endTimestamps, synchronous.endTimestamps);
    expect(asyncResult.bars.length, synchronous.bars.length);
    for (var index = 0; index < synchronous.bars.length; index++) {
      final expected = synchronous.bars[index];
      final actual = asyncResult.bars[index];
      expect(actual.open, expected.open);
      expect(actual.high, expected.high);
      expect(actual.low, expected.low);
      expect(actual.close, expected.close);
    }
  });

  test('empty tick window does not invent Range bars', () {
    final timeline = RangeBarTimeline.build(const <MarketTick>[], 1);
    expect(timeline.bars, isEmpty);
    expect(timeline.endTickIndices, isEmpty);
    expect(timeline.endTimestamps, isEmpty);
    expect(timeline.visibleBarsThroughTick(100), 0);
    expect(timeline.closedBarCount, 0);
    expect(timeline.visibleClosedBarsThroughTick(100), 0);
  });

  test('Range drawings rebase using BID event rather than candle shift', () {
    final originalTicks = [
      MarketTick(100, 100),
      MarketTick(101, 101),
      MarketTick(102, 102),
      MarketTick(103, 103),
    ];
    final previous = RangeBarTimeline.build(originalTicks, 1);
    final prefix = [
      MarketTick(90, 100.5),
      MarketTick(91, 99.5),
      MarketTick(92, 98.5),
    ];
    final rebuilt = RangeBarTimeline.build([...prefix, ...originalTicks], 1);
    final oldBar = previous.endTickIndices.indexOf(2);
    final mapped = rebuilt.rebaseOldBarIndex(
      oldEndTickIndices: previous.endTickIndices,
      oldIndex: oldBar,
      prependedTicks: prefix.length,
      anchorPrice: previous.bars[oldBar].close,
    );
    expect(mapped, isNotNull);
    // No mapped bar can originate from ticks after the anchor market event.
    expect(rebuilt.endTickIndices[mapped!],
        lessThanOrEqualTo(prefix.length + previous.endTickIndices[oldBar]));
    expect(
        rebuilt.rebaseOldBarIndex(
          oldEndTickIndices: previous.endTickIndices,
          oldIndex: -1,
          prependedTicks: prefix.length,
          anchorPrice: 100,
        ),
        isNull);
  });

  test('Range drawing rebase never borrows an unrevealed future event', () {
    final rebuilt = RangeBarTimeline.build(const [
      MarketTick(90, 100.5),
      MarketTick(100, 100),
      MarketTick(101, 101),
    ], 1);
    expect(
        rebuilt.rebaseOldBarIndex(
          oldEndTickIndices: const [0], // the original forming candle
          oldIndex: 0,
          prependedTicks: 1,
          anchorPrice: 100,
        ),
        isNull);
  });
}
