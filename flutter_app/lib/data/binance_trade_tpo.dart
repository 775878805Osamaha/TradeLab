import 'dart:math' as math;

import 'causal_market_event_tape.dart';

typedef BinanceTpoPrint = ({
  int aggregateId,
  int firstTradeId,
  int lastTradeId,
  int utcMs,
  int priceUnits,
});

typedef BinanceTpoCell = ({
  int block,
  int row,
  int witnessOrdinal,
  int witnessUtcMs,
});

/// Independent source contract for Binance Spot compressed trade rows.
///
/// Binance groups trades at identical price and time within a taker order:
/// https://developers.binance.com/en/docs/catalog/core-trading-spot-trading/api/rest-api/market
/// Here they are admitted only with unbroken aggregate and underlying trade
/// IDs across page seams. Repeated prints do not add more TPO letters.
/// A source print is not a reconstructed quote, candle or price path.
abstract final class BinanceTpoSpotAdmission {
  static const maxSourceRows = 100000;
  static const maxPageRows = 1000;
  static const maxExact = 9007199254740991;
  static const priceScale = 100000000;

  static int _decimalUnits(Object? raw) {
    if (raw is! String || !RegExp(r'^\d{1,8}(\.\d{1,8})?$').hasMatch(raw)) {
      throw const FormatException('Unverified Binance spot price');
    }
    final pieces = raw.split('.');
    final value = int.parse(pieces[0]) * priceScale +
        (pieces.length > 1 ? int.parse(pieces[1].padRight(8, '0')) : 0);
    if (value < 1 || value > maxExact) {
      throw const FormatException('Price outside exact grid');
    }
    return value;
  }

  static int spotTickUnits(String symbol, Object? exchangeInfo) {
    if (!RegExp(r'^[A-Z0-9]{2,20}$').hasMatch(symbol) ||
        exchangeInfo is! Map ||
        exchangeInfo['symbols'] is! List ||
        (exchangeInfo['symbols'] as List).length != 1) {
      throw const FormatException('Unverified symbol metadata');
    }
    final info = (exchangeInfo['symbols'] as List).single;
    if (info is! Map ||
        info['symbol'] != symbol ||
        info['isSpotTradingAllowed'] != true ||
        info['status'] != 'TRADING' ||
        info['filters'] is! List) {
      throw const FormatException('Unverified Spot symbol');
    }
    final filters = (info['filters'] as List).where(
        (filter) => filter is Map && filter['filterType'] == 'PRICE_FILTER');
    if (filters.length != 1)
      throw const FormatException('Ambiguous Spot tick size');
    return _decimalUnits((filters.single as Map)['tickSize']);
  }

  static BinanceTpoPrint parsePrint(Object? item, int tickUnits) {
    if (item is! Map ||
        item['a'] is! int ||
        item['f'] is! int ||
        item['l'] is! int ||
        item['T'] is! int ||
        item['m'] is! bool) {
      throw const FormatException('Invalid Binance aggregate trade');
    }
    final a = item['a'] as int, f = item['f'] as int, last = item['l'] as int;
    final utc = item['T'] as int;
    final price = _decimalUnits(item['p']);
    if (a < 0 ||
        a > maxExact ||
        f < 0 ||
        last < f ||
        last > maxExact ||
        utc <= 0 ||
        utc > CausalMarketEventTape.maxUtcMs ||
        tickUnits < 1 ||
        price % tickUnits != 0) {
      throw const FormatException('Invalid aggregate identity, UTC or grid');
    }
    return (
      aggregateId: a,
      firstTradeId: f,
      lastTradeId: last,
      utcMs: utc,
      priceUnits: price
    );
  }

  /// Both witnesses are mandatory: one print strictly before the opening
  /// boundary and one immediately following the closing boundary in ID order.
  /// The returned prefix is immutable and contains no post-window tail beyond
  /// that right witness. Each REST page must be <= its documented cap.
  static List<BinanceTpoPrint> qualifyPages(
    Iterable<Iterable<Object?>> pages, {
    required int tickUnits,
    required int startUtcMs,
    required int endUtcMs,
    required int admittedAtUtcMs,
  }) {
    final builder = BinanceTpoWindowAdmission(
      tickUnits: tickUnits,
      startUtcMs: startUtcMs,
      endUtcMs: endUtcMs,
      admittedAtUtcMs: admittedAtUtcMs,
    );
    for (final page in pages) {
      builder.appendPage(page);
      if (builder.complete) break;
    }
    return builder.finish().source;
  }
}

final class BinanceTpoQualifiedWindow {
  const BinanceTpoQualifiedWindow._(this.tickUnits, this.startUtcMs,
      this.endUtcMs, this.admittedAtUtcMs, this.source);
  final int tickUnits, startUtcMs, endUtcMs, admittedAtUtcMs;
  final List<BinanceTpoPrint> source;
}

/// Streaming admission with fixed source bounds. Each validated page can be
/// discarded once projected into typed source records. A failed admission
/// is terminal and cannot publish any prefix or resume through the gap.
final class BinanceTpoWindowAdmission {
  BinanceTpoWindowAdmission({
    required this.tickUnits,
    required this.startUtcMs,
    required this.endUtcMs,
    required this.admittedAtUtcMs,
  }) {
    if (startUtcMs < 0 ||
        endUtcMs <= startUtcMs ||
        admittedAtUtcMs < endUtcMs ||
        admittedAtUtcMs > CausalMarketEventTape.maxUtcMs ||
        tickUnits < 1 ||
        tickUnits > BinanceTpoSpotAdmission.maxExact) {
      throw const FormatException('Invalid or unfinished TPO window');
    }
  }

  final int tickUnits, startUtcMs, endUtcMs, admittedAtUtcMs;
  final _rows = <BinanceTpoPrint>[];
  BinanceTpoPrint? _prior;
  bool _complete = false, _failed = false;
  bool get complete => _complete && !_failed;
  int? get nextAggregateId => _prior == null ? null : _prior!.aggregateId + 1;
  BinanceTpoPrint? get lastWitness => _failed ? null : _prior;

  void appendPage(
    Iterable<Object?> page, {
    int? expectedFromId,
    int? minimumUtcMs,
    int? maximumUtcMs,
  }) {
    if (_failed || _complete) throw StateError('TPO admission is terminal');
    try {
      var count = 0;
      for (final raw in page) {
        if (++count > BinanceTpoSpotAdmission.maxPageRows) {
          throw const FormatException('Binance page exceeds 1,000 rows');
        }
        final next = BinanceTpoSpotAdmission.parsePrint(raw, tickUnits);
        if ((count == 1 &&
                expectedFromId != null &&
                expectedFromId != next.aggregateId) ||
            next.utcMs > admittedAtUtcMs ||
            (minimumUtcMs != null && next.utcMs < minimumUtcMs) ||
            (maximumUtcMs != null && next.utcMs > maximumUtcMs)) {
          throw const FormatException(
              'Aggregate page violates requested identity or clock');
        }
        final previous = _prior;
        if (previous == null) {
          if (next.utcMs >= startUtcMs) {
            throw const FormatException('Missing left boundary witness');
          }
        } else if (next.aggregateId != previous.aggregateId + 1 ||
            next.firstTradeId != previous.lastTradeId + 1 ||
            next.utcMs < previous.utcMs) {
          throw const FormatException('Aggregate page gap or unordered source');
        }
        _prior = next;
        // Even the unused remainder of the terminal page must validate.
        if (_complete) continue;
        if (next.utcMs < startUtcMs) {
          // A verified prelude may span multiple pages. Keep precisely the
          // nearest preceding aggregate, not a guessed boundary price.
          _rows
            ..clear()
            ..add(next);
          continue;
        }
        if (_rows.length >= BinanceTpoSpotAdmission.maxSourceRows ||
            next.lastTradeId - _rows.first.firstTradeId >=
                BinanceTpoSpotAdmission.maxSourceRows) {
          throw const FormatException(
              'TPO source exceeds the 100,000-trade bound');
        }
        _rows.add(next);
        if (next.utcMs >= endUtcMs) _complete = true;
      }
      if (count == 0) throw const FormatException('Missing aggregate page');
    } catch (_) {
      _failed = true;
      _rows.clear();
      rethrow;
    }
  }

  BinanceTpoQualifiedWindow finish() {
    if (!complete)
      throw const FormatException('Missing right boundary witness');
    return BinanceTpoQualifiedWindow._(tickUnits, startUtcMs, endUtcMs,
        admittedAtUtcMs, List.unmodifiable(_rows));
  }
}

/// Time-price opportunities count trade-observed visits, not trade size.
/// One UTC block contributes one letter at a price row, regardless of how many
/// prints occurred there. Empty blocks and untraded price gaps are not filled.
/// https://www.tradingview.com/support/solutions/43000725590-time-price-opportunity-charts-explained/
/// This is a trade-witnessed TradeLab profile, not TV matching or an OHLC
/// approximation. Cells become visible only once this whole profile qualifies.
typedef BinanceTpoValueArea = ({
  int lowRow,
  int highRow,
  int occupied,
  int total,
  int percent,
});

final class BinanceTradeTpo {
  BinanceTradeTpo._(
      this.firstRow,
      this.lastRow,
      this.rowTicks,
      this.tickUnits,
      this.blockCount,
      this.startUtcMs,
      this.endUtcMs,
      this.blockMinutes,
      this.stamps,
      this.tape)
      : _cellIndex = Map.unmodifiable({
          for (final mark in stamps) (mark.block, mark.row): mark,
        });

  static const supportedBlockMinutes = [5, 10, 15, 30, 60, 120, 240];
  static const maxBlocks = 48;
  static const maxPriceRows = 480;
  static const maxCells = 12000;
  final int firstRow, lastRow, rowTicks, tickUnits, blockCount;
  final List<BinanceTpoCell> stamps;
  final List<BinanceTpoPrint> tape;
  final int startUtcMs, endUtcMs, blockMinutes;
  final Map<(int, int), BinanceTpoCell> _cellIndex;
  int get underlyingTrades =>
      tape.last.lastTradeId - tape.first.firstTradeId + 1;

  /// The occupied row with most distinct witnessed blocks, not trades or
  /// volume. Highest block count is the documented TPO POC definition:
  /// https://www.tradingview.com/support/solutions/43000713306-time-price-opportunity-tpo-indicator/
  /// Explicit local tie-break: closest to the occupied midrange,
  /// then the lower row. [stamps] are ordered by descending row and
  /// ascending block, so firstCell is the earliest observed block there.
  late final ({BinanceTpoCell firstCell, int count}) pointOfControl =
      _pointOfControl();

  ({BinanceTpoCell firstCell, int count}) _pointOfControl() {
    int distance(int row) =>
        (2 * (row - firstRow) - (lastRow - firstRow)).abs();
    var best = stamps.first, bestCount = 0;
    for (var i = 0; i < stamps.length;) {
      final first = stamps[i];
      var end = i + 1;
      while (end < stamps.length && stamps[end].row == first.row) {
        end++;
      }
      final count = end - i;
      final gap = distance(first.row), bestGap = distance(best.row);
      if (count > bestCount ||
          (count == bestCount &&
              (gap < bestGap || (gap == bestGap && first.row < best.row)))) {
        best = first;
        bestCount = count;
      }
      i = end;
    }
    return (firstCell: best, count: bestCount);
  }

  /// Time value area, based only on occupied row/block pairs.
  ///
  /// Expansion follows TradingView's documented one-row comparison: higher
  /// count; closest to POC on a tie; higher row if still tied. The starting
  /// POC uses this project's explicitly disclosed tie-break above.
  /// Traversed empty bands contribute zero and never become witnesses.
  BinanceTpoValueArea valueArea({int percent = 70}) {
    RangeError.checkValueInInterval(percent, 1, 100, 'percent');
    final counts = List<int>.filled(lastRow - firstRow + 1, 0);
    for (final stamp in stamps) {
      counts[stamp.row - firstRow]++;
    }
    final middle = pointOfControl.firstCell.row - firstRow;
    var low = middle, high = middle, occupied = counts[middle];
    var lowOccupied = middle, highOccupied = middle;
    final target = stamps.length * percent;
    while (occupied * 100 < target) {
      final below = low - 1, above = high + 1;
      final leftCount = below < 0 ? -1 : counts[below];
      final rightCount = above >= counts.length ? -1 : counts[above];
      if (rightCount > leftCount ||
          (rightCount == leftCount && above - middle <= middle - below)) {
        high = above;
        if (rightCount > 0) highOccupied = high;
        occupied += rightCount;
      } else {
        low = below;
        if (leftCount > 0) lowOccupied = low;
        occupied += leftCount;
      }
    }
    return (
      lowRow: firstRow + lowOccupied,
      highRow: firstRow + highOccupied,
      occupied: occupied,
      total: stamps.length,
      percent: percent,
    );
  }

  late final defaultValueArea = valueArea();

  /// Earliest occupied block on this grid row, not a manufactured witness.
  BinanceTpoCell? firstCellInRow(int row) {
    if (row < firstRow || row > lastRow) return null;
    for (var block = 0; block < blockCount; block++) {
      final cell = _cellIndex[(block, row)];
      if (cell != null) return cell;
    }
    return null;
  }

  /// Step in UTC on the current price row, skipping unwitnessed blocks.
  /// The starting cell must match a witnessed cell in this projection.
  BinanceTpoCell? adjacentOccupiedBlock(
    BinanceTpoCell from, {
    required bool later,
  }) {
    if (_cellIndex[(from.block, from.row)] != from) return null;
    final step = later ? 1 : -1;
    for (var block = from.block + step;
        block >= 0 && block < blockCount;
        block += step) {
      final cell = _cellIndex[(block, from.row)];
      if (cell != null) return cell;
    }
    return null;
  }

  /// Find the cell occupied by this exact admitted aggregate print. The
  /// receipt seam witnesses cannot occupy cells; an altered print or a
  /// different print at the same time/price cannot inherit the selection.
  BinanceTpoCell? cellForExactPrint(BinanceTpoPrint print) {
    if (print.utcMs < startUtcMs || print.utcMs >= endUtcMs) return null;
    var lo = 0, hi = tape.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (tape[mid].aggregateId < print.aggregateId) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == tape.length || tape[lo] != print) return null;
    return _cellIndex[(
      (print.utcMs - startUtcMs) ~/ (blockMinutes * 60000),
      print.priceUnits ~/ (rowTicks * tickUnits),
    )];
  }

  int rowCeilingUnits(int row) {
    final floor = rowFloorUnits(row);
    final largestTick =
        BinanceTpoSpotAdmission.maxExact ~/ tickUnits * tickUnits;
    return floor + math.min(largestTick - floor, (rowTicks - 1) * tickUnits);
  }

  String letter(int block) {
    RangeError.checkValueInInterval(block, 0, blockCount - 1);
    return String.fromCharCode(block < 26 ? 65 + block : 97 + block - 26);
  }

  int rowFloorUnits(int row) => row * rowTicks * tickUnits;
  BinanceTpoPrint witness(BinanceTpoCell cell) {
    if (_cellIndex[(cell.block, cell.row)] != cell) {
      throw ArgumentError('No such price-time cell in this TPO profile');
    }
    return tape[cell.witnessOrdinal];
  }

  factory BinanceTradeTpo.fromSpotAggregatePages({
    required Iterable<Iterable<Object?>> pages,
    required int tickUnits,
    required int startUtcMs,
    required int endUtcMs,
    required int admittedAtUtcMs,
    required int blockMinutes,
    required int rowTicks,
  }) {
    validateSchedule(
        startUtcMs: startUtcMs, endUtcMs: endUtcMs, blockMinutes: blockMinutes);
    if (tickUnits < 1 ||
        rowTicks < 1 ||
        rowTicks > BinanceTpoSpotAdmission.maxExact ~/ tickUnits) {
      throw const FormatException('Unsupported TPO grid');
    }
    final admission = BinanceTpoWindowAdmission(
        tickUnits: tickUnits,
        startUtcMs: startUtcMs,
        endUtcMs: endUtcMs,
        admittedAtUtcMs: admittedAtUtcMs);
    for (final page in pages) {
      admission.appendPage(page);
      if (admission.complete) break;
    }
    return BinanceTradeTpo.fromQualifiedWindow(admission.finish(),
        blockMinutes: blockMinutes, rowTicks: rowTicks);
  }

  static int validateSchedule({
    required int startUtcMs,
    required int endUtcMs,
    required int blockMinutes,
  }) {
    if (!supportedBlockMinutes.contains(blockMinutes)) {
      throw const FormatException('Unsupported TPO time block');
    }
    final interval = blockMinutes * 60000;
    final blocks = (endUtcMs - startUtcMs) ~/ interval;
    if (startUtcMs < 0 ||
        startUtcMs % interval != 0 ||
        endUtcMs % interval != 0 ||
        blocks < 2 ||
        blocks > maxBlocks) {
      throw const FormatException(
          'TPO requires 2–48 aligned whole time blocks');
    }
    return blocks;
  }

  factory BinanceTradeTpo.fromQualifiedWindow(
    BinanceTpoQualifiedWindow window, {
    required int blockMinutes,
    required int rowTicks,
  }) {
    final startUtcMs = window.startUtcMs, endUtcMs = window.endUtcMs;
    final tickUnits = window.tickUnits;
    if (rowTicks < 1 ||
        rowTicks > BinanceTpoSpotAdmission.maxExact ~/ tickUnits) {
      throw const FormatException('Unsupported TPO grid');
    }
    final blocks = validateSchedule(
        startUtcMs: startUtcMs, endUtcMs: endUtcMs, blockMinutes: blockMinutes);
    final interval = blockMinutes * 60000;
    final source = window.source;
    final cells = <(int, int), BinanceTpoCell>{};
    final width = tickUnits * rowTicks;
    int? minRow;
    var maxRow = 0;
    for (final (ordinal, trade) in source.indexed) {
      if (trade.utcMs < startUtcMs || trade.utcMs >= endUtcMs) continue;
      final block = (trade.utcMs - startUtcMs) ~/ interval;
      final row = trade.priceUnits ~/ width;
      minRow = math.min(minRow ?? row, row);
      maxRow = math.max(maxRow, row);
      if (maxRow - minRow + 1 > maxPriceRows) {
        throw const FormatException('TPO visible price span exceeds 480 rows');
      }
      final key = (block, row);
      if (cells.containsKey(key)) continue;
      if (cells.length >= maxCells) {
        throw const FormatException('TPO occupied cells exceed 12,000');
      }
      cells[key] = (
        block: block,
        row: row,
        witnessOrdinal: ordinal,
        witnessUtcMs: trade.utcMs
      );
    }
    if (minRow == null)
      throw const FormatException('No observed trades in TPO window');
    final ordered = cells.values.toList()
      ..sort((a, b) =>
          a.row == b.row ? a.block.compareTo(b.block) : b.row.compareTo(a.row));
    return BinanceTradeTpo._(minRow, maxRow, rowTicks, tickUnits, blocks,
        startUtcMs, endUtcMs, blockMinutes, List.unmodifiable(ordered), source);
  }
}
