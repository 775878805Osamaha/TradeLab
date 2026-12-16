import 'dart:collection';

import '../data/confirmed_line_break.dart';
import '../data/causal_market_event_tape.dart';
import 'pine_chart_adapter.dart';

typedef PineLineBreakGap = ({int priorCloseUtcMs, int nextOpenUtcMs});

/// Deliberately separate dimensions: synthetic lines may be fewer than
/// market rows. Treating line indices as market-bar indices is invalid.
final class PineCloseLineBreak {
  const PineCloseLineBreak._(
      this.market, this.tape, this.gapCount, this.recentGaps);
  static const gapDisplayLimit = 24;
  final PineChartPrefix market;
  final int gapCount;
  final List<PineLineBreakGap> recentGaps;
  final CausalMarketEventTape<PineChartCandle, PriceBreakLine> tape;
  List<PriceBreakLine> get lines => tape.events;

  factory PineCloseLineBreak.fromRevealed(
    List<PineChartCandle> source,
    int revealedCount, {
    required int linesToCompare,
    required int maxLines,
  }) {
    if (revealedCount < 0 ||
        revealedCount > source.length ||
        revealedCount > 100000) {
      throw RangeError.value(revealedCount, 'revealedCount');
    }
    final projector = ConfirmedLineBreak(
      lookback: linesToCompare,
      maxLines: maxLines,
    );
    final market = PineChartPrefix.freeze(source.take(revealedCount));
    final lines = <PriceBreakLine>[];
    int? priorCloseUtcMs;
    var gapCount = 0;
    final gaps = Queue<PineLineBreakGap>();
    for (final row in market) {
      final c = row.candle;
      if (!c.low.isFinite ||
          !c.high.isFinite ||
          !c.open.isFinite ||
          c.low <= 0 ||
          c.low > c.open ||
          c.open > c.high ||
          c.low > c.close ||
          c.close > c.high) {
        throw const FormatException('Invalid market OHLC for Line Break');
      }
      final priorClose = priorCloseUtcMs;
      var discontinuity = false;
      if (priorClose != null && row.openUtcMs != priorClose) {
        discontinuity = true;
        gapCount++;
        gaps.addLast(
            (priorCloseUtcMs: priorClose, nextOpenUtcMs: row.openUtcMs));
        if (gaps.length > gapDisplayLimit) gaps.removeFirst();
      }
      if (projector.ingest(
        closeUtcMs: row.closeUtcMs,
        close: c.close,
        confirmed: row.confirmed,
        beginsSegment: discontinuity,
      )
          case final line?) {
        lines.add(line);
      }
      priorCloseUtcMs = row.closeUtcMs;
    }
    return PineCloseLineBreak._(
      market,
      CausalMarketEventTape<PineChartCandle, PriceBreakLine>(
        source: market,
        events: lines,
        timestampOfSource: (bar) => bar.closeUtcMs,
        sourceOrdinalOf: (line) => line.sourceOrdinal,
        sourceUtcOf: (line) => line.sourceCloseUtcMs,
      ),
      gapCount,
      List.unmodifiable(gaps),
    );
  }
}
