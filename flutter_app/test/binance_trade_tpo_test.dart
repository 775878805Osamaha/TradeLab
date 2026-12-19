import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/binance_trade_tpo.dart';

const minute = 60000;
const block = 30 * minute;
const start = 1764549000000;
const end = start + 2 * block;
const tick = 1000000;

Map<String, Object> trade(int index, int ms, int cents,
        {int? first, int? last}) =>
    {
      'a': index + 2000,
      'f': first ?? index + 4000,
      'l': last ?? index + 4000,
      'T': ms,
      'p': '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}',
      'q': '0.001',
      'm': index.isEven,
    };

BinanceTradeTpo analyze(
  Iterable<Iterable<Object?>> pages, {
  int row = 10,
  int open = start,
  int close = end,
  int cutoff = end + minute,
}) =>
    BinanceTradeTpo.fromSpotAggregatePages(
        pages: pages,
        tickUnits: tick,
        startUtcMs: open,
        endUtcMs: close,
        admittedAtUtcMs: cutoff,
        blockMinutes: 30,
        rowTicks: row);

void main() {
  test(
      'two real 30-minute blocks: deduplicates visits, retains gaps and exact witnesses',
      () {
    final profile = analyze([
      [
        trade(0, start - 1, 10000),
        trade(1, start, 10005),
        trade(2, start, 10006),
        trade(3, start + block - 1, 10090)
      ],
      [
        trade(4, start + block, 10005),
        trade(5, end - 1, 10060),
        trade(6, end, 10100),
        trade(7, end + 2, 10101)
      ],
    ]);
    expect(profile.tape.last.aggregateId, 2006);
    expect(profile.tape.length, 7);
    expect(profile.blockCount, 2);
    expect(
        profile.stamps.map((c) =>
            (profile.letter(c.block), c.row, profile.witness(c).aggregateId)),
        [
          ('A', 1009, 2003),
          ('B', 1006, 2005),
          ('A', 1000, 2001),
          ('B', 1000, 2004),
        ]);
    expect(profile.rowFloorUnits(1009), 10090000000);
    expect(profile.stamps.any((c) => c.row == 1008), false);
    expect(profile.stamps.any((c) => c.row == 1010), false);
    final cell = profile.stamps.first;
    expect(
        () => profile.witness((
              block: cell.block,
              row: cell.row,
              witnessOrdinal: 0,
              witnessUtcMs: cell.witnessUtcMs
            )),
        throwsArgumentError);
  });

  test('time POC counts unique occupied blocks and breaks midpoint ties lower',
      () {
    final profile = analyze([
      [
        trade(0, start - 1, 9900),
        trade(1, start, 10000),
        trade(2, start + 1, 10010),
        trade(3, start + 2, 10030),
        for (var i = 0; i < 5; i++) trade(4 + i, start + 3 + i, 10020),
        trade(9, start + 8, 10040),
        trade(10, start + block, 10010),
        trade(11, start + block + 1, 10030),
        trade(12, end, 10000),
      ],
    ]);
    final poc = profile.pointOfControl;
    // Lower of equally central two-block rows; the midpoint row had more
    // trades, but only one occupied time block.
    expect((poc.firstCell.row, poc.firstCell.block, poc.count), (1001, 0, 2));
    expect(profile.witness(poc.firstCell).aggregateId, 2002);
    final va = profile.defaultValueArea;
    expect((va.lowRow, va.highRow, va.occupied, va.total), (1001, 1003, 5, 7));
    final tight = profile.valueArea(percent: 40);
    expect((tight.lowRow, tight.highRow, tight.occupied), (1001, 1002, 3),
        reason: 'equally close adjacent rows expand upward first');
    expect(() => profile.valueArea(percent: 0), throwsRangeError);
    expect(() => profile.valueArea(percent: 101), throwsRangeError);
  });

  test('sparse value area traverses empty rows without assigning witnesses',
      () {
    final profile = analyze([
      [
        trade(0, start - 1, 9900),
        trade(1, start, 10000),
        trade(2, start + 1, 10010),
        trade(3, start + 2, 10070),
        trade(4, start + block, 10010),
        trade(5, end, 10000),
      ],
    ]);
    final va = profile.valueArea(percent: 100);
    expect((va.lowRow, va.highRow, va.occupied, va.total), (1000, 1007, 4, 4));
    expect(profile.stamps.any((stamp) => stamp.row == 1004), isFalse);
  });

  test(
      'requires exact page seam/raw IDs and two enclosing witnesses under bounded rows',
      () {
    final left = trade(0, start - 1, 10000);
    final first = trade(1, start, 10000);
    final right = trade(2, end, 10000);
    expect(
        () => analyze([
              [first, right]
            ]),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first]
            ]),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first],
              [
                {...right, 'a': 2003}
              ]
            ]),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first],
              [
                {...right, 'f': 4003, 'l': 4003}
              ]
            ]),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first, right]
            ], cutoff: end - 1),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first, right]
            ], open: start + 1),
        throwsFormatException);
    expect(
        () => analyze([
              [left, first, right]
            ], close: start + block),
        throwsFormatException);
    expect(
        () => analyze([
              [
                left,
                trade(1, start, 10000),
                trade(2, end - 1, 10481),
                trade(3, end, 10481)
              ]
            ], row: 1),
        throwsFormatException);
    expect(
        () => analyze([
              [
                left,
                trade(1, start, 10000, first: 4001, last: 104000),
                trade(2, end, 10000, first: 104001, last: 104001)
              ]
            ]),
        throwsFormatException);
  });

  test(
      'independent set oracle for 720 prints over 3 blocks and 2 page boundaries',
      () {
    final random = Random(810);
    final prints = <Map<String, Object>>[trade(0, start - 1700, 10021)];
    final points = <(int, int)>[];
    for (var i = 1; i <= 720; i++) {
      final ts = start + i * 7000;
      final cents = 10017 + random.nextInt(350);
      prints.add(trade(i, ts, cents));
      points.add((ts, cents));
    }
    final close = start + 3 * block;
    prints.add(trade(721, close + 1, 10231));
    final profile = analyze(
        [prints.take(121), prints.skip(121).take(323), prints.skip(444)],
        close: close, cutoff: close + minute, row: 5);
    final expected = <(int, int)>{};
    for (var i = 0; i < 3; i++) {
      final min = start + i * block, max = min + block;
      for (final (time, cents) in points) {
        if (time >= min && time < max) expected.add((i, cents ~/ 5));
      }
    }
    expect(profile.stamps.map((c) => (c.block, c.row)).toSet(), expected);
    expect(profile.stamps.length, expected.length);
    for (final cell in profile.stamps) {
      final first = points.indexWhere((p) =>
          (p.$1 - start) ~/ block == cell.block && p.$2 ~/ 5 == cell.row);
      expect(cell.witnessOrdinal, first + 1);
      expect(profile.witness(cell).utcMs, points[first].$1);
    }
  });

  final officialFixture = Platform.environment['TRADELAB_TPO_OFFICIAL_FIXTURE'];
  test(
      'optional verified Binance archive replay matches external Decimal and set receipt',
      () {
    final directory = Platform.environment['TRADELAB_TPO_OFFICIAL_FIXTURE'];
    if (directory == null) return;
    final raw =
        jsonDecode(File('$directory/profile.json').readAsStringSync()) as Map;
    final source = (raw['rows'] as List).cast<Object?>();
    final profile = BinanceTradeTpo.fromSpotAggregatePages(
      pages: [
        for (var start = 0; start < source.length; start += 1000)
          source.skip(start).take(1000)
      ],
      tickUnits: raw['tickUnits'] as int,
      startUtcMs: raw['startUtcMs'] as int,
      endUtcMs: raw['endUtcMs'] as int,
      admittedAtUtcMs: raw['admittedAtUtcMs'] as int,
      blockMinutes: 30,
      rowTicks: raw['rowTicks'] as int,
    );
    expect(profile.tape.length, raw['aggregateRows']);
    expect(profile.underlyingTrades, raw['underlyingTrades']);
    expect(profile.stamps.length, raw['cells']);
    expect(profile.firstRow, raw['firstRow']);
    expect(profile.lastRow, raw['lastRow']);
    expect(profile.tape.first.aggregateId, raw['leftAggregateId']);
    expect(profile.tape.last.aggregateId, raw['rightAggregateId']);
    expect(
        profile.stamps
            .map((c) => [c.block, c.row, profile.witness(c).aggregateId]),
        (raw['expectedCells'] as List));
  },
      skip: officialFixture == null
          ? 'Requires verified Binance fixture'
          : false);
}
