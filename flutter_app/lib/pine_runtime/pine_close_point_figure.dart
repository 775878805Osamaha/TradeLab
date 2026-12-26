import '../data/causal_market_event_tape.dart';
import 'pine_chart_adapter.dart';
import 'pine_confirmed_gap_ledger.dart';

/// A compact, inclusive set of observed grid crossings in one direction on
/// one source close. Indices are display-only; fills never take grid prices.
typedef PointFigureRun = ({
  int sourceOrdinal,
  int sourceUtcMs,
  int segment,
  int column,
  bool rising,
  int firstBox,
  int lastBox,
});

/// One revealed column summarized without materializing individual boxes.
typedef PointFigureColumnReceipt = ({
  int column,
  bool rising,
  int lowBox,
  int highBox,
  int boxes,
  int firstEventIndex,
  int lastEventIndex,
  MarketEventAddress firstWitness,
  MarketEventAddress lastWitness,
});

/// Traditional (fixed box size, fixed reversal count) Point & Figure from
/// confirmed closes. Grid origin and first-column initialization are explicit
/// TradeLab conventions, not unverified claims about another chart engine.
///
/// Reference:
/// https://www.tradingview.com/support/solutions/43000502276-learn-using-point-and-figure-charts/
///
/// Zero-origin grid. Each continuous window seeds from the lower grid level
/// containing its first confirmed close, and emits nothing for that first bar.
/// The next grid crossing determines initial direction. Reversals require an
/// exact displacement of at least N whole boxes from the last printed level.
/// Missing candles terminate the current path and reseed; highs/lows and
/// unfinished closes never infer a crossing. One-step-back is not supported.
final class PineClosePointFigure {
  PineClosePointFigure._(this.tape, this.boxUnits, this.reversalBoxes,
      this.calibrationBars, this.gapLedger);
  final CausalMarketEventTape<PineChartCandle, PointFigureRun> tape;
  final int boxUnits;
  final int reversalBoxes;
  final int? calibrationBars;
  final PineConfirmedGapLedger gapLedger;

  static const int unitScale = 100000000;

  /// Boundary conversion, not price rounding. A decimal not represented
  /// exactly by this grid precision is rejected rather than shifted.
  static int _units(double price) {
    if (!price.isFinite || price <= 0 || price >= 1e10) {
      throw const FormatException('Point & Figure price outside exact range');
    }
    final decimal = price.toStringAsFixed(8);
    if (double.parse(decimal) != price) {
      throw const FormatException(
          'Point & Figure price exceeds grid precision');
    }
    return int.parse(decimal.replaceFirst('.', ''));
  }

  double priceForBox(int boxIndex) => (boxIndex * boxUnits) / unitScale;

  /// Exact presentation of the display grid, independent of binary-double
  /// conversion. BigInt also covers empty ruler rows above the source bounds.
  String exactPriceForBox(int boxIndex) {
    final units = BigInt.from(boxIndex) * BigInt.from(boxUnits);
    final scale = BigInt.from(unitScale);
    final digits = units.abs();
    final whole = digits ~/ scale;
    final remainder = digits.remainder(scale);
    final sign = units.isNegative ? '-' : '';
    if (remainder == BigInt.zero) return '$sign$whole';
    final fraction = remainder.toString().padLeft(8, '0');
    return '$sign$whole.${fraction.replaceFirst(RegExp(r'0+$'), '')}';
  }

  int _lowerBound(int from, int to, bool Function(PointFigureRun) precedes) {
    while (from < to) {
      final middle = from + (to - from) ~/ 2;
      if (precedes(tape.events[middle])) {
        from = middle + 1;
      } else {
        to = middle;
      }
    }
    return from;
  }

  /// Report only the admitted prefix of the selected column. Grid bounds
  /// are synthetic; each endpoint separately proves a raw source close.
  PointFigureColumnReceipt? columnReceipt(MarketEventAddress address,
      {required int revealedSourceCount}) {
    final selected =
        tape.resolve(address, revealedSourceCount: revealedSourceCount);
    if (selected == null) return null;
    final column = selected.display.column;
    final first =
        _lowerBound(0, selected.eventIndex + 1, (run) => run.column < column);
    final last = _lowerBound(
            selected.eventIndex,
            tape.visibleCount(revealedSourceCount),
            (run) => run.column <= column) -
        1;
    final begin = tape.events[first], end = tape.events[last];
    return (
      column: column,
      rising: begin.rising,
      lowBox: begin.rising ? begin.firstBox : end.lastBox,
      highBox: begin.rising ? end.lastBox : begin.firstBox,
      boxes: (begin.firstBox - end.lastBox).abs() + 1,
      firstEventIndex: first,
      lastEventIndex: last,
      firstWitness:
          tape.addressAt(first, revealedSourceCount: revealedSourceCount)!,
      lastWitness:
          tape.addressAt(last, revealedSourceCount: revealedSourceCount)!,
    );
  }

  /// Jump across the current column's compressed runs, using the closest
  /// chronological witness across that boundary. Hidden runs never qualify.
  MarketEventAddress? adjacentColumnWitness(
    MarketEventAddress current, {
    required bool later,
    required int revealedSourceCount,
  }) {
    final column =
        columnReceipt(current, revealedSourceCount: revealedSourceCount);
    if (column == null) return null;
    final neighbor = later ? column.lastEventIndex + 1 : column.firstEventIndex - 1;
    return tape.addressAt(neighbor, revealedSourceCount: revealedSourceCount);
  }

  /// Resolve one displayed box into its exact raw source close, without
  /// expanding the synthetic grid or seeking into hidden source rows.
  MarketEventAddress? addressForBox({
    required int column,
    required int boxIndex,
    required int revealedSourceCount,
  }) {
    final count = tape.visibleCount(revealedSourceCount);
    if (column < 0 || boxIndex <= 0 || count == 0) return null;
    final first = _lowerBound(0, count, (run) => run.column < column);
    if (first == count || tape.events[first].column != column) return null;
    final ascending = tape.events[first].rising;
    final end = _lowerBound(first, count, (run) => run.column <= column);
    final i = _lowerBound(first, end,
        (run) => ascending ? run.lastBox < boxIndex : run.lastBox > boxIndex);
    if (i == end) return null;
    final run = tape.events[i];
    if (ascending ? boxIndex < run.firstBox : boxIndex > run.firstBox) {
      return null;
    }
    return tape.addressAt(i, revealedSourceCount: revealedSourceCount);
  }

  factory PineClosePointFigure.fromRevealed(
    List<PineChartCandle> source,
    int revealedCount, {
    required double boxSize,
    required int reversalBoxes,
  }) =>
      PineClosePointFigure._project(source, revealedCount,
          reversalBoxes: reversalBoxes, fixedBox: _units(boxSize));

  /// A single grid calibrated from the ATR seed of contiguous earlier
  /// confirmed raw candles. Later bars cannot move the grid or old columns.
  factory PineClosePointFigure.fromCalibratedAtr(
    List<PineChartCandle> source,
    int revealedCount, {
    required int length,
    required int reversalBoxes,
  }) {
    if (length < 2 || length > 100 || revealedCount < length) {
      throw const FormatException(
          'P&F ATR calibration needs 2–100 confirmed candles');
    }
    return PineClosePointFigure._project(source, revealedCount,
        reversalBoxes: reversalBoxes, calibrationBars: length);
  }

  factory PineClosePointFigure._project(
    List<PineChartCandle> source,
    int revealedCount, {
    required int reversalBoxes,
    int? fixedBox,
    int? calibrationBars,
  }) {
    if (revealedCount < 0 ||
        revealedCount > source.length ||
        revealedCount > 100000) {
      throw RangeError.value(revealedCount, 'revealedCount');
    }
    if (reversalBoxes < 2 || reversalBoxes > 100000000) {
      throw RangeError.value(reversalBoxes, 'reversalBoxes');
    }
    final market = PineChartPrefix.freeze(source.take(revealedCount));
    final box = fixedBox ?? _calibrate(market, calibrationBars!);
    final startOrdinal = (calibrationBars ?? 1) - 1;
    final runs = <PointFigureRun>[];
    final gaps = PineConfirmedGapRecorder();
    var segment = 0, column = -1, direction = 0, tip = 0;
    int? previousClose;
    for (final (sourceOrdinal, row) in market.indexed.skip(startOrdinal)) {
      if (!row.confirmed) break;
      final units = _units(row.candle.close);
      // Positive prices use floor for upward crossings, ceiling for downward
      // crossings. A closing price between grid lines cannot reach either
      // untouched line by implicit rounding.
      final up = units ~/ box;
      final down = up + (units % box == 0 ? 0 : 1);
      if (previousClose == null || row.openUtcMs != previousClose) {
        if (previousClose != null) {
          gaps.observe(previousClose, row.openUtcMs);
          segment++;
        }
        previousClose = row.closeUtcMs;
        direction = 0;
        tip = up;
        continue;
      }
      previousClose = row.closeUtcMs;

      final rising = switch (direction) {
        0 when up > tip => true,
        0 when down < tip => false,
        1 when up > tip => true,
        1 when tip - down >= reversalBoxes => false,
        -1 when down < tip => false,
        -1 when up - tip >= reversalBoxes => true,
        _ => null,
      };
      if (rising == null) continue;
      final step = rising ? 1 : -1;
      if (step != direction) {
        column++;
        direction = step;
      }
      final firstBox = tip + step;
      tip = rising ? up : down;
      runs.add((
        sourceOrdinal: sourceOrdinal,
        sourceUtcMs: row.closeUtcMs,
        segment: segment,
        column: column,
        rising: rising,
        firstBox: firstBox,
        lastBox: tip,
      ));
    }
    return PineClosePointFigure._(
      CausalMarketEventTape<PineChartCandle, PointFigureRun>(
        source: market,
        events: runs,
        timestampOfSource: (row) => row.closeUtcMs,
        sourceOrdinalOf: (run) => run.sourceOrdinal,
        sourceUtcOf: (run) => run.sourceUtcMs,
      ),
      box,
      reversalBoxes,
      calibrationBars,
      gaps.seal(),
    );
  }
  static int _calibrate(Iterable<PineChartCandle> market, int length) {
    var trSum = BigInt.zero;
    int? priorClose, priorUtc;
    for (final row in market.take(length)) {
      if (!row.confirmed || (priorUtc != null && row.openUtcMs != priorUtc)) {
        throw const FormatException(
            'P&F ATR calibration is not contiguous and closed');
      }
      final high = _units(row.candle.high), low = _units(row.candle.low);
      final close = _units(row.candle.close);
      final open = _units(row.candle.open);
      if (low > close || close > high || low > open || open > high) {
        throw const FormatException('Invalid raw ATR calibration candle');
      }
      var range = high - low;
      final before = priorClose;
      if (before != null) {
        final a = (high - before).abs(), b = (low - before).abs();
        if (a > range) range = a;
        if (b > range) range = b;
      }
      trSum += BigInt.from(range);
      priorUtc = row.closeUtcMs;
      priorClose = close;
    }
    if (trSum == BigInt.zero) {
      throw const FormatException(
          'P&F ATR calibration has zero observed range');
    }
    final n = BigInt.from(length);
    return ((trSum + n - BigInt.one) ~/ n).toInt();
  }
}
