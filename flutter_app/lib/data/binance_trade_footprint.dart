import 'dart:math' as math;

import 'binance_trade_range.dart';
import 'binance_witnessed_trade_intervals.dart';
import 'causal_market_event_tape.dart';

typedef FootprintLevel = ({
  int priceFloor,
  int priceCeiling,
  BigInt buy,
  BigInt sell,
  int buyTrades,
  int sellTrades,
});

/// Unfinished-auction evidence uses the actual traded extreme prices,
/// not the edge or subtotal of a multi-tick display band. The official
/// reference describes an unfinished high with aggressor sells and an
/// unfinished low with aggressor buys; this local readout does not project
/// a level into the future:
/// https://www.tradingview.com/support/solutions/43000726164-volume-footprint-charts-a-complete-guide/
typedef FootprintAuctionEdges = ({
  int high,
  int low,
  BigInt sellAtHigh,
  BigInt buyAtLow,
});

final class FootprintInterval {
  FootprintInterval._({
    required this.startUtcMs,
    required this.endUtcMs,
    required this.boundaryWitnessOrdinal,
    required this.boundaryWitnessUtcMs,
    required this.firstTradeOrdinal,
    required this.lastTradeOrdinal,
    required this.buy,
    required this.sell,
    required this.auctionEdges,
    required List<FootprintLevel> levels,
  }) : levels = List.unmodifiable(levels);

  final int startUtcMs, endUtcMs, boundaryWitnessOrdinal, boundaryWitnessUtcMs;
  final int firstTradeOrdinal, lastTradeOrdinal;
  final BigInt buy, sell;
  final List<FootprintLevel> levels;

  /// Null for a single-price interval; no distinct extremes to classify.
  final FootprintAuctionEdges? auctionEdges;
  BigInt get delta => buy - sell;

  /// Highest actual base-asset volume in this closed interval; on an exact
  /// tie prefer the lower band. Neither volume nor price is interpolated.
  late final FootprintLevel? pointOfControl = _findPointOfControl();

  FootprintLevel? _findPointOfControl() {
    FootprintLevel? best;
    var peak = BigInt.zero;
    for (final band in levels) {
      final total = band.buy + band.sell;
      if (best == null ||
          total > peak ||
          (total == peak && band.priceFloor < best.priceFloor)) {
        best = band;
        peak = total;
      }
    }
    return best;
  }

  int get trades => lastTradeOrdinal - firstTradeOrdinal + 1;
}

/// A cumulative, closed-print observation scoped to one uninterrupted run.
typedef FootprintCumulativeDelta = ({
  bool resetAfterGap,
  int intervals,
  int firstTradeOrdinal,
  int lastTradeOrdinal,
  int boundaryWitnessOrdinal,
  BigInt buy,
  BigInt sell,
  BigInt delta,
});

/// Fixed range of contiguous closed intervals from a single admitted tape.
typedef FootprintVolumeProfile = ({
  int startUtcMs,
  int endUtcMs,
  int trades,
  BigInt buy,
  BigInt sell,
  List<FootprintLevel> levels,
  FootprintLevel pointOfControl,
});

/// Volume-based value area. TPO counts time blocks and has different
/// termination semantics. The profile here contains only witnessed prints.
/// https://www.tradingview.com/support/solutions/43000502040-volume-profile-indicators-basic-concepts/
typedef FootprintValueArea = ({
  int low, int high, int percent, BigInt included, BigInt total,
});

FootprintValueArea footprintValueArea(FootprintVolumeProfile profile,
    {required int bandWidth, int percent = 70}) {
  RangeError.checkValueInInterval(percent, 1, 100, 'percent');
  if (bandWidth < 1 || bandWidth > 9007199254740991 || profile.levels.isEmpty) {
    throw const FormatException('Invalid value-area grid');
  }
  final rows = profile.levels;
  BigInt volume(int i) => rows[i].buy + rows[i].sell;
  var buy = BigInt.zero, sell = BigInt.zero;
  var middle = 0;
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row.priceFloor < 0 || row.priceCeiling > 9007199254740991 ||
        row.priceFloor % bandWidth != 0 || row.priceCeiling < row.priceFloor ||
        row.priceCeiling - row.priceFloor >= bandWidth ||
        (i > 0 && row.priceFloor >= rows[i - 1].priceFloor) ||
        row.buy.isNegative || row.sell.isNegative || volume(i) <= BigInt.zero) {
      throw const FormatException('Invalid value-area band');
    }
    buy += row.buy;
    sell += row.sell;
    // Use the same lower-price tie break as the admitted volume profile.
    if (volume(i) >= volume(middle)) middle = i;
  }
  if (profile.pointOfControl != rows[middle] || buy != profile.buy || sell != profile.sell) {
    throw const FormatException('Inconsistent value-area totals');
  }
  final total = buy + sell;
  final target = total * BigInt.from(percent);
  final scale = BigInt.from(100);
  var included = volume(middle);
  var top = middle, bottom = middle;
  final center = rows[middle].priceFloor;
  while (included * scale < target && (top > 0 || bottom + 1 < rows.length)) {
    final above = top - 1, below = bottom + 1;
    bool useHigh;
    if (above < 0 || below == rows.length) {
      useHigh = above >= 0;
    } else {
      final high = rows[above].priceFloor, low = rows[below].priceFloor;
      final higherNeighbor = high - rows[top].priceFloor == bandWidth;
      final lowerNeighbor = rows[bottom].priceFloor - low == bandWidth;
      // Missing price bands within this witnessed range have zero prints.
      // Jump to the next occupied row in the same order as a dense grid.
      // In a two-sided empty gap distance ties visit the upper row first.
      if (higherNeighbor != lowerNeighbor) {
        useHigh = higherNeighbor;
      } else if (higherNeighbor && volume(above) != volume(below)) {
        useHigh = volume(above) > volume(below);
      } else {
        useHigh = high - center <= center - low;
      }
    }
    final next = included + volume(useHigh ? above : below);
    if (next * scale > target) break;
    included = next;
    if (useHigh) {
      top = above;
    } else {
      bottom = below;
    }
  }
  return (low: rows[bottom].priceFloor, high: rows[top].priceCeiling,
      included: included, total: total, percent: percent);
}

enum FootprintPrintSide { all, buy, sell }

/// Subset of a verified price-band receipt. Binance Spot buyer-maker means
/// the aggressor sold. Keep original order, parse exact base quantities, and
/// make no synthetic prints for a side with no observations.
({List<BinanceRangeTrade> trades, BigInt base, BigInt quote})
    footprintPrintsBySide(
  Iterable<BinanceRangeTrade> trades,
  FootprintPrintSide side,
) {
  final visible = <BinanceRangeTrade>[];
  var base = BigInt.zero, quote = BigInt.zero;
  for (final trade in trades) {
    if ((side == FootprintPrintSide.buy && trade.buyerMaker) ||
        (side == FootprintPrintSide.sell && !trade.buyerMaker)) {
      continue;
    }
    visible.add(trade);
    final amount = BinanceSpotBaseQuantity.fromAdmittedDecimal(trade.quantity);
    base += amount;
    quote += BigInt.from(trade.priceUnits) * amount;
  }
  return (trades: List.unmodifiable(visible), base: base, quote: quote);
}

typedef FootprintImbalance = ({bool buy, bool sell});

/// Compare only immediately adjacent, observed price bands and positive
/// volumes. Absent bands or zero sides do not create infinite ratios.
Map<int, FootprintImbalance> footprintDiagonalImbalances(
    FootprintInterval interval,
    {required int tickUnits,
    required int thresholdPercent}) {
  if (tickUnits <= 0 || thresholdPercent < 100 || thresholdPercent > 1000) {
    throw RangeError('Unsupported Footprint imbalance settings');
  }
  final threshold = BigInt.from(thresholdPercent);
  final hundred = BigInt.from(100);
  final result = <int, FootprintImbalance>{};

  for (var i = 1; i < interval.levels.length; i++) {
    final upper = interval.levels[i - 1];
    final lower = interval.levels[i];
    if (upper.priceFloor - lower.priceCeiling != tickUnits ||
        upper.buy <= BigInt.zero ||
        lower.sell <= BigInt.zero) {
      continue;
    }
    if (upper.buy * hundred > lower.sell * threshold) {
      final old = result[upper.priceFloor];
      result[upper.priceFloor] = (buy: true, sell: old?.sell ?? false);
    } else if (lower.sell * hundred > upper.buy * threshold) {
      final old = result[lower.priceFloor];
      result[lower.priceFloor] = (buy: old?.buy ?? false, sell: true);
    }
  }
  return Map.unmodifiable(result);
}

class _Cell {
  var buy = BigInt.zero, sell = BigInt.zero;
  int buyTrades = 0, sellTrades = 0;
}

/// A quantity-conserving maker-side footprint for one admitted Binance Spot
/// trade snapshot. Prices are grouped into whole exchange ticks; quantities
/// are base-asset decimals, never floating point or distributed candle volume.
/// A buyer who is the resting maker means a sell-aggressor trade.
/// https://developers.binance.com/en/docs/products/spot/faqs/spot_glossary
///
/// A populated interval is displayed only if the contiguous input has a
/// witness strictly before its start and a later trade at/after its end. This
/// excludes both edge (potentially partial) buckets, without trusting a clock
/// or backfilling hypothetical trades. The event tape uses the right witness
/// as its visibility boundary, not the interval's final internal trade.
final class BinanceTradeFootprint {
  BinanceTradeFootprint._(this.intervalMs, this.ticksPerLevel, this.tape);

  static const supportedIntervals = BinanceWitnessedTradeIntervals.supported;
  static const maxTicksPerLevel = 100000;

  final int intervalMs, ticksPerLevel;
  final CausalMarketEventTape<BinanceRangeTrade, FootprintInterval> tape;

  /// Resolve a contributing print in a fully witnessed bucket, not a
  /// right-boundary-only trade or a nearby bucket.
  int? eventContainingTrade(int ordinal) {
    if (ordinal < 0 || ordinal >= tape.source.length) return null;
    final events = tape.events;
    var lo = 0, hi = events.length;
    while (lo < hi) {
      final mid = lo + ((hi - lo) >> 1);
      if (events[mid].lastTradeOrdinal < ordinal) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < events.length && events[lo].firstTradeOrdinal <= ordinal
        ? lo
        : null;
  }

  // One prefix per immutable projection. Always resolve the requested
  // witness first. A backwards seek never reads a later prefix.
  ({int index, FootprintCumulativeDelta value})? _prefix;

  /// Sum this and preceding contiguous witnessed intervals in this tape.
  /// An omitted time interval resets the run; do not imply a session total.
  /// No source following the exact selected right witness can contribute.
  FootprintCumulativeDelta? cumulativeDelta(MarketEventAddress address,
      {required int revealedSourceCount}) {
    final resolved =
        tape.resolve(address, revealedSourceCount: revealedSourceCount);
    if (resolved == null) return null;
    final cached = _prefix;
    if (cached != null && cached.index == resolved.eventIndex) {
      return cached.value;
    }
    final last = resolved.display;
    var first = last;
    var startOrdinal = last.firstTradeOrdinal;
    var count = 1;
    var resetAfterGap = false;
    var buy = last.buy, sell = last.sell;
    for (var i = resolved.eventIndex - 1; i >= 0; i--) {
      final previous = tape.events[i];
      if (previous.endUtcMs != first.startUtcMs ||
          previous.lastTradeOrdinal + 1 != first.firstTradeOrdinal) {
        resetAfterGap = true;
        break;
      }
      if (cached != null && cached.index == i) {
        final prefix = cached.value;
        startOrdinal = prefix.firstTradeOrdinal;
        buy += prefix.buy;
        sell += prefix.sell;
        count += prefix.intervals;
        resetAfterGap = prefix.resetAfterGap;
        break;
      }
      first = previous;
      startOrdinal = first.firstTradeOrdinal;
      buy += first.buy;
      sell += first.sell;
      count++;
    }
    final result = (
      resetAfterGap: resetAfterGap,
      intervals: count,
      firstTradeOrdinal: startOrdinal,
      lastTradeOrdinal: last.lastTradeOrdinal,
      boundaryWitnessOrdinal: last.boundaryWitnessOrdinal,
      buy: buy,
      sell: sell,
      delta: buy - sell,
    );
    _prefix = (index: resolved.eventIndex, value: result);
    return result;
  }

  /// Sum actual trade bands between two fully revealed interval addresses.
  /// Both endpoints may be chosen in either order. A gap is not represented
  /// as zero trading activity, and no candle-based estimator is used.
  FootprintVolumeProfile? volumeProfile(
    MarketEventAddress a,
    MarketEventAddress b, {
    required int revealedSourceCount,
  }) {
    final x = tape.resolve(a, revealedSourceCount: revealedSourceCount);
    final y = tape.resolve(b, revealedSourceCount: revealedSourceCount);
    if (x == null || y == null) return null;
    final lower = math.min(x.eventIndex, y.eventIndex);
    final upper = math.max(x.eventIndex, y.eventIndex);
    final bins = <int, FootprintLevel>{};
    var buy = BigInt.zero, sell = BigInt.zero, trades = 0;
    for (var i = lower; i <= upper; i++) {
      final event = tape.events[i];
      if (i > lower) {
        final previous = tape.events[i - 1];
        if (previous.endUtcMs != event.startUtcMs ||
            previous.lastTradeOrdinal + 1 != event.firstTradeOrdinal) {
          return null;
        }
      }
      buy += event.buy;
      sell += event.sell;
      trades += event.trades;
      for (final level in event.levels) {
        final old = bins[level.priceFloor];
        bins[level.priceFloor] = old == null
            ? level
            : (
                priceFloor: level.priceFloor,
                priceCeiling: level.priceCeiling,
                buy: level.buy + old.buy,
                sell: level.sell + old.sell,
                buyTrades: level.buyTrades + old.buyTrades,
                sellTrades: level.sellTrades + old.sellTrades,
              );
      }
    }
    final sorted = bins.values.toList()
      ..sort((a, b) => b.priceFloor.compareTo(a.priceFloor));
    if (sorted.isEmpty) return null;
    final poc = sorted.reduce(
        (high, low) => high.buy + high.sell > low.buy + low.sell ? high : low);
    return (
      startUtcMs: tape.events[lower].startUtcMs,
      endUtcMs: tape.events[upper].endUtcMs,
      trades: trades,
      buy: buy,
      sell: sell,
      levels: List.unmodifiable(sorted),
      pointOfControl: poc,
    );
  }

  /// Returns only actual prints contributing to this already witnessed
  /// price/time cell. A retired/hidden interval cannot be drilled into.
  List<BinanceRangeTrade> bandTrades(
      MarketEventAddress address, FootprintLevel band,
      {required int revealedSourceCount}) {
    return _prints(address, band, revealedSourceCount);
  }

  /// Full closed interval in admitted trade order, excluding its right witness.
  List<BinanceRangeTrade> intervalTrades(MarketEventAddress address,
          {required int revealedSourceCount}) =>
      _prints(address, null, revealedSourceCount);

  List<BinanceRangeTrade> _prints(MarketEventAddress address,
      FootprintLevel? band, int revealedSourceCount) {
    final resolved =
        tape.resolve(address, revealedSourceCount: revealedSourceCount);
    if (resolved == null ||
        (band != null && !resolved.display.levels.contains(band))) {
      throw const FormatException('Unverified Footprint source band');
    }
    final interval = resolved.display;
    final selected = <BinanceRangeTrade>[];
    var buy = BigInt.zero, sell = BigInt.zero;
    var buyCount = 0, sellCount = 0;
    for (var ordinal = interval.firstTradeOrdinal;
        ordinal <= interval.lastTradeOrdinal;
        ordinal++) {
      final trade = tape.source[ordinal];
      if (band != null &&
          (trade.priceUnits < band.priceFloor ||
              trade.priceUnits > band.priceCeiling)) continue;
      selected.add(trade);
      final quantity =
          BinanceSpotBaseQuantity.fromAdmittedDecimal(trade.quantity);
      if (trade.buyerMaker) {
        sell += quantity;
        sellCount++;
      } else {
        buy += quantity;
        buyCount++;
      }
    }
    if (buy != (band?.buy ?? interval.buy) ||
        sell != (band?.sell ?? interval.sell) ||
        (band == null
            ? selected.length != interval.lastTradeOrdinal - interval.firstTradeOrdinal + 1
            : buyCount != band.buyTrades || sellCount != band.sellTrades)) {
      throw const FormatException('Footprint trade conservation failed');
    }
    return List.unmodifiable(selected);
  }

  static String quantityLabel(BigInt quantity) =>
      BinanceSpotBaseQuantity.label(quantity);

  factory BinanceTradeFootprint.fromSnapshot(
    BinanceTradeRange snapshot, {
    required int intervalMs,
    required int ticksPerLevel,
    int? revealedSourceCount,
  }) {
    RangeError.checkValueInInterval(ticksPerLevel, 1, maxTicksPerLevel);
    final revealed = revealedSourceCount ?? snapshot.trades.length;
    final source = snapshot.trades;
    final events = <FootprintInterval>[];
    const maxExact = 9007199254740991;
    if (ticksPerLevel > maxExact ~/ snapshot.tickUnits) {
      throw RangeError.value(ticksPerLevel, 'ticksPerLevel');
    }
    final width = ticksPerLevel * snapshot.tickUnits;
    final maxGrid = maxExact ~/ snapshot.tickUnits * snapshot.tickUnits;

    for (final interval in BinanceWitnessedTradeIntervals.inPrefix(snapshot,
        intervalMs: intervalMs, revealedSourceCount: revealed)) {
      final cells = <int, _Cell>{};
      var buy = BigInt.zero, sell = BigInt.zero;
      var high = source[interval.firstTradeOrdinal].priceUnits, low = high;
      var sellAtHigh = BigInt.zero, buyAtLow = BigInt.zero;
      for (var j = interval.firstTradeOrdinal;
          j <= interval.lastTradeOrdinal;
          j++) {
        final trade = source[j];
        final price = trade.priceUnits;
        if (price > high) {
          high = price;
          sellAtHigh = BigInt.zero;
        }
        if (price < low) {
          low = price;
          buyAtLow = BigInt.zero;
        }
        final priceFloor = price ~/ width * width;
        final cell = cells.putIfAbsent(priceFloor, _Cell.new);
        final quantity =
            BinanceSpotBaseQuantity.fromAdmittedDecimal(trade.quantity);
        if (trade.buyerMaker) {
          cell.sell += quantity;
          cell.sellTrades++;
          sell += quantity;
          if (price == high) sellAtHigh += quantity;
        } else {
          cell.buy += quantity;
          cell.buyTrades++;
          buy += quantity;
          if (price == low) buyAtLow += quantity;
        }
      }
      final keys = cells.keys.toList()..sort((a, b) => b.compareTo(a));
      events.add(FootprintInterval._(
        startUtcMs: interval.startUtcMs,
        endUtcMs: interval.endUtcMs,
        boundaryWitnessOrdinal: interval.boundaryWitnessOrdinal,
        boundaryWitnessUtcMs: interval.boundaryWitnessUtcMs,
        firstTradeOrdinal: interval.firstTradeOrdinal,
        lastTradeOrdinal: interval.lastTradeOrdinal,
        buy: buy,
        sell: sell,
        auctionEdges: high == low
            ? null
            : (
                high: high,
                low: low,
                sellAtHigh: sellAtHigh,
                buyAtLow: buyAtLow
              ),
        levels: [
          for (final key in keys)
            (
              priceFloor: key,
              priceCeiling: math.min(maxGrid, key + width - snapshot.tickUnits),
              buy: cells[key]!.buy,
              sell: cells[key]!.sell,
              buyTrades: cells[key]!.buyTrades,
              sellTrades: cells[key]!.sellTrades,
            ),
        ],
      ));
    }

    return BinanceTradeFootprint._(
      intervalMs,
      ticksPerLevel,
      CausalMarketEventTape<BinanceRangeTrade, FootprintInterval>(
        source: source.take(revealed),
        events: events,
        timestampOfSource: (trade) => trade.utcMs,
        sourceOrdinalOf: (interval) => interval.boundaryWitnessOrdinal,
        sourceUtcOf: (interval) => interval.boundaryWitnessUtcMs,
      ),
    );
  }
}
