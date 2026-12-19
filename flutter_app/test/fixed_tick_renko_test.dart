import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/fixed_tick_renko.dart';

void main() {
  List<(int, int, int, int)> rows(List<RenkoBrick> bricks) => [
        for (final brick in bricks)
          (
            brick.openTicks,
            brick.closeTicks,
            brick.sourceOrdinal,
            brick.sourceUtcMs
          ),
      ];

  test('continues by one box and reverses only after two full boxes', () {
    final renko = FixedTickRenko(boxTicks: 10, maxBricks: 20);
    expect(renko.ingest(utcMs: 1, priceTicks: 100), isEmpty);
    expect(renko.ingest(utcMs: 2, priceTicks: 109), isEmpty);
    expect(rows(renko.ingest(utcMs: 3, priceTicks: 129)),
        [(100, 110, 2, 3), (110, 120, 2, 3)]);
    expect(renko.ingest(utcMs: 4, priceTicks: 101), isEmpty);
    expect(rows(renko.ingest(utcMs: 5, priceTicks: 100)), [(110, 100, 4, 5)]);
    expect(rows(renko.ingest(utcMs: 6, priceTicks: 75)),
        [(100, 90, 5, 6), (90, 80, 5, 6)]);
    expect(renko.ingest(utcMs: 7, priceTicks: 99), isEmpty);
    expect(rows(renko.ingest(utcMs: 8, priceTicks: 100)), [(90, 100, 7, 8)]);
  });

  test('ordered same-time events are represented distinctly, never fabricated',
      () {
    final renko = FixedTickRenko(boxTicks: 10, maxBricks: 20);
    renko.ingest(utcMs: 1000, priceTicks: 100);
    expect(rows(renko.ingest(utcMs: 1000, priceTicks: 120)),
        [(100, 110, 1, 1000), (110, 120, 1, 1000)]);
    expect(rows(renko.ingest(utcMs: 1000, priceTicks: 90)),
        [(110, 100, 2, 1000), (100, 90, 2, 1000)]);
  });

  test('capacity and invalid events leave chronology and anchor unchanged', () {
    final renko = FixedTickRenko(boxTicks: 10, maxBricks: 3);
    renko.ingest(utcMs: 10, priceTicks: 100);
    expect(renko.ingest(utcMs: 11, priceTicks: 110), hasLength(1));
    expect(() => renko.ingest(utcMs: 20, priceTicks: 150),
        throwsA(isA<RenkoCapacityException>()));
    expect(() => renko.ingest(utcMs: 9, priceTicks: 100), throwsArgumentError);
    expect(() => renko.ingest(utcMs: 20, priceTicks: 0), throwsArgumentError);
    expect(renko.sourceEvents, 2);
    expect(renko.emittedBricks, 1);
    final two = renko.ingest(utcMs: 12, priceTicks: 130);
    expect(rows(two), [(110, 120, 2, 12), (120, 130, 2, 12)]);
    expect(two.clear, throwsUnsupportedError);
    expect(renko.ingest(utcMs: 13, priceTicks: 131), isEmpty);
    expect(renko.emittedBricks, 3);
  });

  test('large jump uses exact integer math and fails before allocating', () {
    final max = FixedTickRenko.maxExactTickValue;
    final renko = FixedTickRenko(boxTicks: 1, maxBricks: 1);
    renko.ingest(utcMs: 0, priceTicks: max);
    expect(() => renko.ingest(utcMs: 1, priceTicks: 1),
        throwsA(isA<RenkoCapacityException>()));
    expect(rows(renko.ingest(utcMs: 2, priceTicks: max - 1)),
        [(max, max - 1, 1, 2)]);
    expect(
        () => FixedTickRenko(boxTicks: 0, maxBricks: 1), throwsArgumentError);
    expect(() => FixedTickRenko(boxTicks: 1, maxBricks: 100001),
        throwsArgumentError);
  });
  test('optimized batch matches an independent brick-by-brick oracle', () {
    final rng = Random(789);
    final renko = FixedTickRenko(boxTicks: 7, maxBricks: 10000);
    var price = 5000, close = price, rising = false, started = false;
    expect(renko.ingest(utcMs: 0, priceTicks: price), isEmpty);
    for (var i = 1; i <= 1500; i++) {
      price += rng.nextInt(45) - 22;
      final expected = <(int, int, int, int)>[];
      while (true) {
        if (price >= close + (started && !rising ? 14 : 7)) {
          final open = close + (started && !rising ? 7 : 0);
          close = open + 7;
          expected.add((open, close, i, i ~/ 3));
          started = true;
          rising = true;
        } else if (price <= close - (started && rising ? 14 : 7)) {
          final open = close - (started && rising ? 7 : 0);
          close = open - 7;
          expected.add((open, close, i, i ~/ 3));
          started = true;
          rising = false;
        } else {
          break;
        }
      }
      expect(rows(renko.ingest(utcMs: i ~/ 3, priceTicks: price)), expected,
          reason: 'same verified source event at index $i');
    }
  });
}
