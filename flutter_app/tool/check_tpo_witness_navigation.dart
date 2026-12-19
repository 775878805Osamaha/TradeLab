import '../lib/data/binance_trade_tpo.dart';

void main() {
  const start = 1764583200000, block = 300000, count = 8;
  var checked = 0;
  for (var seed = 1; seed <= 256; seed++) {
    var ordinal = 0;
    final trades = <Map<String, Object>>[];
    void add(int utc, int price) {
      trades.add({
        'a': ordinal + 1,
        'f': ordinal + 10,
        'l': ordinal + 10,
        'T': utc,
        'p': '100.${price.toString().padLeft(2, '0')}',
        'q': '0.001',
        'm': false,
      });
      ordinal++;
    }

    add(start - 1, 5);
    for (var b = 0; b < count; b++) {
      for (var row = 0; row < 7; row++) {
        if (b == 0 || ((seed * (b + 7)) >> row) & 3 == 1) {
          add(start + b * block + row, row);
        }
      }
    }
    add(start + count * block, 5);
    final result = BinanceTradeTpo.fromSpotAggregatePages(
      pages: [trades],
      tickUnits: 1000000,
      startUtcMs: start,
      endUtcMs: start + count * block,
      admittedAtUtcMs: start + count * block,
      blockMinutes: 5,
      rowTicks: 1,
    );
    for (final from in result.stamps) {
      for (final later in [true, false]) {
        final candidates = result.stamps
            .where(
              (c) =>
                  c.row == from.row &&
                  (later ? c.block > from.block : c.block < from.block),
            )
            .toList();
        final expected = candidates.isEmpty
            ? null
            : (later ? candidates.first : candidates.last);
        if (result.adjacentOccupiedBlock(from, later: later) != expected ||
            result.adjacentOccupiedBlock((
                  block: from.block,
                  row: from.row,
                  witnessOrdinal: from.witnessOrdinal + 1,
                  witnessUtcMs: from.witnessUtcMs,
                ), later: later) !=
                null) {
          throw StateError('Wrong or fabricated TPO witness');
        }
        checked++;
      }
    }
  }
  print('Passed $checked witnessed adjacency and altered-cell comparisons');
}
