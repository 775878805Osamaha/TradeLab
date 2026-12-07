import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/range_bar_builder.dart';

void main() {
  test('starts with a forming bar and no artificial completion', () {
    final bars = RangeBarBuilder(1);
    bars.appendBidTick(100);
    bars.appendBidTick(100.7);
    expect(bars.closed, isEmpty);
    expect(bars.forming!.close, 100.7);
  });

  test('closes on the observed quote and does not split price gaps', () {
    final bars = RangeBarBuilder(1);
    bars.appendBidTick(100);
    bars.appendBidTick(102.3);
    expect(bars.closed.single.close, 102.3);
    expect(bars.forming, isNull);
    bars.appendBidTick(100.9);
    expect(bars.closed.last.open, 102.3);
    expect(bars.closed.last.close, 100.9);
  });

  test('future ticks cannot modify already closed bars', () {
    final bars = RangeBarBuilder(.5);
    bars.appendBidTick(50);
    bars.appendBidTick(50.7);
    final first = bars.closed.first;
    bars.appendBidTick(46);
    expect(first.open, 50);
    expect(first.close, 50.7);
    expect(bars.closed.first.close, first.close);
  });

  test('one exact pip closes EURUSD on both sides without drawing early', () {
    final bars = RangeBarBuilder(10 * 0.00001);
    bars.appendBidTick(1.1);
    bars.appendBidTick(1.10009);
    expect(bars.closed, isEmpty);
    bars.appendBidTick(1.10010);
    expect(bars.closed.single.close, 1.10010);
    bars.appendBidTick(1.10001);
    expect(bars.closedCount, 1);
    bars.appendBidTick(1.10000);
    expect(bars.closedCount, 2);
    expect(bars.closed.last.close, 1.10000);
  });

  test('closes Gold by high-low at exact decimal boundaries', () {
    final bars = RangeBarBuilder(3 * .01);
    bars.appendBidTick(2330.17);
    bars.appendBidTick(2330.19);
    expect(bars.closedCount, 0);
    bars.appendBidTick(2330.16);
    final first = bars.closed.single;
    expect([first.open, first.high, first.low, first.close],
        [2330.17, 2330.19, 2330.16, 2330.16]);
    expect(bars.snapshot(), hasLength(1));
    expect(bars.forming, isNull);
    bars.appendBidTick(2330.14);
    expect(bars.forming!.open, 2330.16);
    expect(bars.forming!.close, 2330.14);
  });

  test('capped history rejects the next close atomically', () {
    final bars = RangeBarBuilder(.01, maxClosedBars: 1);
    bars.appendBidTick(100);
    bars.appendBidTick(100.02);
    expect(bars.closedCount, 1);
    expect(() => bars.appendBidTick(100.04),
        throwsA(isA<RangeBarCapacityException>()));
    expect(bars.closedCount, 1);
    expect(bars.forming, isNull);
    expect(bars.closed.single.close, 100.02);
  });

  test('the same supplied BID ticks produce different range sizes', () {
    const ticks = [100.0, 100.4, 100.8, 101.3, 101.9, 102.5];
    final small = RangeBarBuilder(.5);
    final large = RangeBarBuilder(2);
    for (final tick in ticks) {
      small.appendBidTick(tick);
      large.appendBidTick(tick);
    }
    expect(small.closed.length, greaterThan(large.closed.length));
    expect(small.closed.first.close, 100.8);
  });
}
