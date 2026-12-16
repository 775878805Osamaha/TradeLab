import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_point_figure.dart';

PineChartCandle row(int n, double price, {bool confirmed = true}) =>
    PineChartCandle(
      TradeCandle(price, price * 2, price / 2, price),
      1700000100000 + n * 60000,
      1700000100000 + (n + 1) * 60000,
      confirmed: confirmed,
    );

void main() {
  test('column endpoints honor revealed cutoff and never expand the box grid',
      () {
    final source = [
      row(0, 1.0),
      row(1, 10.0),
      row(2, 12.0),
    ];
    final model = PineClosePointFigure.fromRevealed(source, source.length,
        boxSize: .00000001, reversalBoxes: 3);
    final addr = model.tape.addressAt(0, revealedSourceCount: 2)!;
    final before = model.columnReceipt(addr, revealedSourceCount: 2)!;
    expect(before.boxes, 900000000);
    expect(before.lastWitness.sourceOrdinal, 1);
    final more = model.columnReceipt(addr, revealedSourceCount: 3)!;
    expect(more.boxes, 1100000000);
    expect(more.lastWitness.sourceOrdinal, 2);
    expect(model.columnReceipt(addr, revealedSourceCount: 1), isNull);
    final other = PineClosePointFigure.fromRevealed(source, source.length,
        boxSize: 1, reversalBoxes: 3);
    expect(other.columnReceipt(addr, revealedSourceCount: 3), isNull);
  });

  test('ruler grid prints all decimal digits beyond binary-double precision',
      () {
    final model = PineClosePointFigure.fromRevealed(const [], 0,
        boxSize: 0.00000001, reversalBoxes: 3);
    expect(model.exactPriceForBox(999999999999999999), '9999999999.99999999');
    expect(model.exactPriceForBox(200000000), '2');
    expect(model.exactPriceForBox(100000010), '1.0000001');
  });
  test('ATR-seeded P&F grid uses only original closed calibration rows', () {
    PineChartCandle raw(int n, double high, double low, double close,
        {bool confirmed = true}) {
      final time = row(n, close);
      return PineChartCandle(
          TradeCandle(close, high, low, close, sourceVolume: 1),
          time.openUtcMs,
          time.closeUtcMs,
          confirmed: confirmed);
    }

    final rows = [
      raw(0, 102, 98, 100),
      raw(1, 103, 99, 101),
      raw(2, 190, 105, 108),
      raw(3, 110, 100, 105),
      raw(4, 107, 96, 97),
      raw(8, 202, 199, 200),
      raw(9, 210, 200, 208),
    ];
    final chart = PineClosePointFigure.fromCalibratedAtr(rows, rows.length,
        length: 2, reversalBoxes: 2);
    expect(chart.calibrationBars, 2);
    expect(chart.priceForBox(1), 4);
    expect(
        chart.tape.events
            .map((e) => (e.sourceOrdinal, e.segment, e.firstBox, e.lastBox)),
        [(2, 0, 26, 27), (4, 0, 26, 25), (6, 1, 51, 52)]);
    for (var count = 2; count <= rows.length; count++) {
      final prefix = PineClosePointFigure.fromCalibratedAtr(rows, count,
          length: 2, reversalBoxes: 2);
      expect(prefix.boxUnits, chart.boxUnits);
      expect(prefix.tape.events,
          chart.tape.events.where((event) => event.sourceOrdinal < count));
    }
    expect(
        () => PineClosePointFigure.fromCalibratedAtr(rows, 1,
            length: 2, reversalBoxes: 2),
        throwsFormatException);
    expect(
        () => PineClosePointFigure.fromCalibratedAtr(
            [rows.first, raw(3, 103, 99, 101)], 2,
            length: 2, reversalBoxes: 2),
        throwsFormatException);
    expect(
        () => PineClosePointFigure.fromCalibratedAtr(
            [rows.first, raw(1, 103, 99, 101, confirmed: false)], 2,
            length: 2, reversalBoxes: 2),
        throwsFormatException);
  });

  test('exact warm-up, directional grid, reversal equality and gap reseeding',
      () {
    final source = [
      for (final (i, value) in [
        100.2,
        100.99,
        101.0,
        105.4,
        102.1,
        102.0,
        101.01,
        100.9,
        103.9,
        104.0,
      ].indexed)
        row(i, value),
      row(14, 1000),
      row(15, 997),
      row(16, 10000, confirmed: false),
    ];
    final p = PineClosePointFigure.fromRevealed(source, source.length,
        boxSize: 1, reversalBoxes: 3);
    expect(
      p.tape.events.map((p) => (
            p.sourceOrdinal,
            p.segment,
            p.column,
            p.rising,
            p.firstBox,
            p.lastBox
          )),
      [
        (2, 0, 0, true, 101, 101),
        (3, 0, 0, true, 102, 105),
        (5, 0, 1, false, 104, 102),
        (7, 0, 1, false, 101, 101),
        (9, 0, 2, true, 102, 104),
        (11, 1, 3, false, 999, 997),
      ],
    );
    final address = p.tape.addressAt(1, revealedSourceCount: 4)!;
    final selected = p.tape.resolve(address, revealedSourceCount: 4)!;
    expect(selected.market.candle.close, 105.4);
    expect(p.priceForBox(selected.display.lastBox), 105);
    expect(p.tape.resolve(address, revealedSourceCount: 3), isNull);
    expect(p.addressForBox(column: 0, boxIndex: 102, revealedSourceCount: 3),
        isNull);
    expect(p.addressForBox(column: 0, boxIndex: 104, revealedSourceCount: 4),
        address);
    expect(
        p
            .addressForBox(column: 1, boxIndex: 103, revealedSourceCount: 8)
            ?.sourceOrdinal,
        5);
    expect(
        p
            .addressForBox(column: 1, boxIndex: 101, revealedSourceCount: 8)
            ?.sourceOrdinal,
        7);
    expect(p.addressForBox(column: 1, boxIndex: 100, revealedSourceCount: 8),
        isNull);

    for (var end = 0; end <= source.length; end++) {
      final prefix = PineClosePointFigure.fromRevealed(source, end,
          boxSize: 1, reversalBoxes: 3);
      expect(prefix.tape.events,
          p.tape.events.where((p) => p.sourceOrdinal < end));
    }
  });

  test('independent integer-cent oracle scans actual grid levels per close',
      () {
    final rng = Random(172);
    final cents = <int>[10011];
    for (var i = 1; i < 1600; i++) {
      cents.add((cents.last + rng.nextInt(801) - 400).clamp(5000, 15000));
    }
    final source = [
      for (final (i, value) in cents.indexed) row(i, value / 100)
    ];
    for (final size in [12, 25, 105]) {
      for (final reversal in [2, 3, 7]) {
        final expected = <(int, int, int)>[];
        final first =
            List.generate(1 + cents.first ~/ size, (i) => i * size).last;
        int last = first, column = -1;
        bool? rising;
        for (final (ordinal, current) in cents.indexed.skip(1)) {
          final crosses = <int>[];
          if (current > last) {
            for (var candidate = last + size;
                candidate <= current;
                candidate += size) {
              crosses.add(candidate);
            }
          } else {
            for (var candidate = last - size;
                candidate >= current;
                candidate -= size) {
              crosses.add(candidate);
            }
          }
          if (crosses.isEmpty) continue;
          final goingUp = current > last;
          if (rising != null && goingUp != rising && crosses.length < reversal)
            continue;
          if (goingUp != rising) column++;
          rising = goingUp;
          last = crosses.last;
          expected.addAll(crosses.map((level) => (ordinal, column, level)));
        }
        final projection = PineClosePointFigure.fromRevealed(
            source, source.length,
            boxSize: size / 100, reversalBoxes: reversal);
        final actual = <(int, int, int)>[];
        for (final event in projection.tape.events) {
          final step = event.rising ? 1 : -1;
          for (var box = event.firstBox;
              box != event.lastBox + step;
              box += step) {
            actual.add((event.sourceOrdinal, event.column, box * size));
          }
        }
        expect(actual, expected, reason: 'size=$size reversal=$reversal');
      }
    }
  });

  test('tiny box with a large price jump is one bounded synthetic run', () {
    final p = PineClosePointFigure.fromRevealed([row(0, 1), row(1, 10)], 2,
        boxSize: .00000001, reversalBoxes: 3);
    expect(p.tape.events.single.firstBox, 100000001);
    expect(p.tape.events.single.lastBox, 1000000000);
    expect(p.priceForBox(p.tape.events.single.lastBox), 10);
    expect(
        () => PineClosePointFigure.fromRevealed([row(0, 1)], 1,
            boxSize: .000000001, reversalBoxes: 3),
        throwsFormatException);
    expect(
        () => PineClosePointFigure.fromRevealed([row(0, 1)], 1,
            boxSize: 1, reversalBoxes: 1),
        throwsRangeError);
  });
}
