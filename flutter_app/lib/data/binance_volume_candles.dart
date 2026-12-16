import 'dart:math' as math;

import 'binance_trade_range.dart';
import 'binance_witnessed_trade_intervals.dart';
import 'causal_market_event_tape.dart';

typedef BinanceVolumeCandle = ({
  BinanceWitnessedTradeInterval interval,
  int open,
  int high,
  int low,
  int close,
  BigInt volume,
  BigInt quoteNotional,
  int trades,
});

/// Exact observed OHLC and base-asset volume from complete, witnessed UTC
/// intervals of one contiguous public Binance Spot trade snapshot.
final class BinanceVolumeCandles {
  BinanceVolumeCandles._(this.tape);

  final CausalMarketEventTape<BinanceRangeTrade, BinanceVolumeCandle> tape;

  factory BinanceVolumeCandles.fromSnapshot(
    BinanceTradeRange snapshot, {
    required int intervalMs,
    int? revealedSourceCount,
  }) {
    final count = revealedSourceCount ?? snapshot.trades.length;
    final trades = snapshot.trades;
    final candles = <BinanceVolumeCandle>[];
    for (final interval in BinanceWitnessedTradeIntervals.inPrefix(snapshot,
        intervalMs: intervalMs, revealedSourceCount: count)) {
      final open = trades[interval.firstTradeOrdinal].priceUnits;
      final close = trades[interval.lastTradeOrdinal].priceUnits;
      var high = open, low = open;
      var volume = BigInt.zero, quoteNotional = BigInt.zero;
      for (var i = interval.firstTradeOrdinal;
          i <= interval.lastTradeOrdinal;
          i++) {
        final trade = trades[i];
        high = math.max(high, trade.priceUnits);
        low = math.min(low, trade.priceUnits);
        final quantity =
            BinanceSpotBaseQuantity.fromAdmittedDecimal(trade.quantity);
        volume += quantity;
        quoteNotional += BigInt.from(trade.priceUnits) * quantity;
      }
      candles.add((
        interval: interval,
        open: open,
        high: high,
        low: low,
        close: close,
        volume: volume,
        quoteNotional: quoteNotional,
        trades: interval.lastTradeOrdinal - interval.firstTradeOrdinal + 1
      ));
    }
    return BinanceVolumeCandles._(
      CausalMarketEventTape<BinanceRangeTrade, BinanceVolumeCandle>(
        source: trades.take(count),
        events: candles,
        timestampOfSource: (trade) => trade.utcMs,
        sourceOrdinalOf: (candle) => candle.interval.boundaryWitnessOrdinal,
        sourceUtcOf: (candle) => candle.interval.boundaryWitnessUtcMs,
      ),
    );
  }

  /// Exact market prints constituting one already-revealed candle.
  ///
  /// A right witness closes the candle but is never one of its prints.
  /// Foreign or hidden projections cannot be used to request a receipt.
  Iterable<BinanceRangeTrade> sourceTrades(MarketEventAddress address,
      {required int revealedSourceCount}) {
    final hit = tape.resolve(address, revealedSourceCount: revealedSourceCount);
    if (hit == null)
      throw const FormatException('Volume candle is not revealed');
    final interval = hit.display.interval;
    final first = interval.firstTradeOrdinal;
    final last = interval.lastTradeOrdinal;
    final source = tape.source;
    if (first <= 0 ||
        last < first ||
        last + 1 != interval.boundaryWitnessOrdinal ||
        interval.boundaryWitnessOrdinal >= revealedSourceCount ||
        source[first - 1].utcMs >= interval.startUtcMs ||
        source[first].utcMs < interval.startUtcMs ||
        source[last].utcMs >= interval.endUtcMs ||
        hit.market.utcMs < interval.endUtcMs) {
      throw const FormatException(
          'Volume candle source range is not witnessed');
    }
    return source.getRange(first, last + 1);
  }

  /// Confirmed empty elapsed buckets between two adjacent observed candles.
  /// The earlier right witness is the next candle's first print, so there
  /// were no intervening raw trades. Neither response edge qualifies.
  ({int startUtcMs, int endUtcMs, int buckets})? emptyIntervalsBefore(
      int eventIndex) {
    final events = tape.events;
    if (eventIndex < 1 || eventIndex >= events.length) return null;
    final before = events[eventIndex - 1].interval;
    final next = events[eventIndex].interval;
    final span = next.startUtcMs - before.endUtcMs;
    final duration = before.endUtcMs - before.startUtcMs;
    if (span <= 0 ||
        span % duration != 0 ||
        before.boundaryWitnessOrdinal != next.firstTradeOrdinal ||
        before.lastTradeOrdinal + 1 != next.firstTradeOrdinal) return null;
    return (
      startUtcMs: before.endUtcMs,
      endUtcMs: next.startUtcMs,
      buckets: span ~/ duration,
    );
  }

  /// An aggregate can carry a trade across duration changes only when it
  /// actually contains the exact raw ordinal, not its right boundary witness.
  int? eventContainingTrade(int ordinal) {
    final events = tape.events;
    var lo = 0, hi = events.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (events[mid].interval.lastTradeOrdinal < ordinal) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < events.length &&
            events[lo].interval.firstTradeOrdinal <= ordinal
        ? lo
        : null;
  }

  /// The reference defines previous-close direction; this read-only source
  /// refuses to compare across an unwitnessed/empty interval.
  static bool rises(BinanceVolumeCandle bar, BinanceVolumeCandle? prior,
          {required bool previousClose}) =>
      bar.close >=
      (previousClose && prior?.interval.endUtcMs == bar.interval.startUtcMs
          ? prior!.close
          : bar.open);

  /// A local render policy, not a TradingView width-parity claim. The closest
  /// documented principle is that more volume means a wider candle:
  /// https://www.tradingview.com/support/solutions/43000724995-understanding-volume-candle-charts/
  /// Visible widths are 18–86% of one slot, linear against the viewport peak
  /// with a deliberate one-per-thousand raster ratio step. Limit the only
  /// floating-point conversion to a bounded display ratio, after aggregation.
  static double bodyWidthFraction(BigInt volume, BigInt visiblePeak) {
    if (volume.isNegative || visiblePeak.isNegative || volume > visiblePeak) {
      throw ArgumentError('Invalid volume scale');
    }
    if (visiblePeak == BigInt.zero) return .18;
    final step = ((volume * BigInt.from(1000)) ~/ visiblePeak).toInt();
    return (180 + .68 * step) / 1000;
  }
}
