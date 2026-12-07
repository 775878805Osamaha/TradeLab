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

  test('verified suffix matches a full rebuild at every cut and keeps closed bars',
      () async {
    final ticks = [
      const MarketTick(100, 110.17), const MarketTick(100, 110.50),
      const MarketTick(101, 111.17), const MarketTick(101, 112.55),
      const MarketTick(102, 112.73), const MarketTick(115, 112.11),
      const MarketTick(121, 111.55), const MarketTick(121, 113.00),
      const MarketTick(124, 113.23), const MarketTick(129, 113.34),
    ];
    for (final size in [0.3, 1.0, 100.0]) {
      final whole = RangeBarTimeline.build(ticks, size);
      for (var cut = 1; cut < ticks.length; cut++) {
        final covered = ticks[cut - 1].timestamp;
        if (covered == ticks[cut].timestamp) continue;
        final prefix = ticks.take(cut).toList();
        final prior = RangeBarTimeline.build(prefix, size);
        final extended = await prior.appendVerifiedSuffix(
          existingTicks: prefix, suffix: ticks.skip(cut).toList(),
          coveredThroughMs: covered, fromMs: covered + 1,
          toMs: ticks.last.timestamp, priceDistance: size,
        );
        expect(extended.closedBarCount, whole.closedBarCount);
        expect(extended.endTickIndices, whole.endTickIndices);
        expect(extended.endTimestamps, whole.endTimestamps);
        expect(
          extended.bars.map((b) => (b.open, b.high, b.low, b.close)),
          whole.bars.map((b) => (b.open, b.high, b.low, b.close)),
        );
        for (var i = 0; i < prior.closedBarCount; i++) {
          expect(extended.bars[i], same(prior.bars[i]));
        }
      }
    }
  });

  test('suffix refuses coverage gaps, overlap or cap overflow', () async {
    const original = [MarketTick(100, 12), MarketTick(103, 13)];
    final base = RangeBarTimeline.build(original, 1);
    Future<RangeBarTimeline> extend(int start, List<MarketTick> ticks,
        {int maxTicks = 1000000}) =>
      base.appendVerifiedSuffix(
        existingTicks: original, suffix: ticks,
        coveredThroughMs: 108, fromMs: start, toMs: 114,
        priceDistance: 1, maxTicks: maxTicks,
      );
    expect(await extend(109, []), same(base));
    await expectLater(extend(110, [const MarketTick(110, 14)]),
        throwsA(isA<MarketDataException>()));
    await expectLater(extend(109, [const MarketTick(108, 14)]),
        throwsA(isA<MarketDataException>()));
    await expectLater(extend(109, [const MarketTick(109, 14)], maxTicks: 2),
        throwsA(isA<MarketDataException>()));
    expect(base.closedBarCount, 1);
    expect(base.bars.single.close, 13);
  });

  test('live retention crosses the raw tick limit with stable Replay events',
      () async {
    const ticks = [
      MarketTick(100, 12), MarketTick(100, 12.1), MarketTick(101, 13.1),
      MarketTick(101, 13.4), MarketTick(102, 14.5),
      MarketTick(103, 14.7), MarketTick(104, 16),
      MarketTick(104, 16.25), MarketTick(110, 17),
      MarketTick(112, 18),
    ];
    var kept = ticks.take(4).toList();
    var timeline = RangeBarTimeline.build(kept, 1);
    var first = 0;
    var covered = 101;
    for (final next in [5, 6, 8, 9, 10]) {
      final suffix = ticks.where((tick) => tick.timestamp > covered &&
        tick.timestamp <= ticks[next - 1].timestamp).toList();
      final target = ticks[next - 1].timestamp;
      final before = timeline;
      final update = await timeline.extendLiveHistory(
        existingTicks: kept, suffix: suffix, firstTickIndex: first,
        coveredThroughMs: covered, fromMs: covered + 1,
        toMs: target, priceDistance: 1, maxTicks: 5,
      );
      kept = update.ticks;
      timeline = update.timeline;
      first = update.firstTickIndex;
      covered = target;
      final whole = RangeBarTimeline.build(ticks.take(next).toList(), 1);
      expect(kept.length, lessThanOrEqualTo(5));
      expect(kept.first, same(ticks[first]));
      expect(timeline.endTickIndices, whole.endTickIndices);
      expect(timeline.endTimestamps, whole.endTimestamps);
      expect(timeline.closedBarCount, whole.closedBarCount);
      expect(timeline.bars.map((b) => (b.open, b.high, b.low, b.close)),
        whole.bars.map((b) => (b.open, b.high, b.low, b.close)));
      for (var i = 0; i < before.closedBarCount; i++) {
        expect(timeline.bars[i], same(before.bars[i]));
        expect(timeline.visibleClosedBarsThroughTick(before.endTickIndices[i]),
          i + 1);
      }
    }
    expect(first, greaterThan(0));
  });

  test('live retention will not drop an unclosed candle or fill a gap',
      () async {
    const ticks = [MarketTick(100, 12), MarketTick(101, 12.1)];
    final base = RangeBarTimeline.build(ticks, 1);
    Future<Object> next(int from) => base.extendLiveHistory(
      existingTicks: ticks, suffix: const [MarketTick(104, 12.2)],
      firstTickIndex: 0, coveredThroughMs: 101,
      fromMs: from, toMs: 104, priceDistance: 1, maxTicks: 2,
    );
    await expectLater(next(102), throwsA(isA<MarketDataException>()));
    await expectLater(next(104), throwsA(isA<MarketDataException>()));
    expect(base.closedBarCount, 0);
    expect(base.bars.single.open, 12);
  });
}
