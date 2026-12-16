import '../data/causal_market_event_tape.dart';
import 'pine_chart_adapter.dart';
import 'pine_confirmed_gap_ledger.dart';

/// Updates to a directional leg; its starting price is immutable. An extension
/// moves the tip of the same leg without creating a new x-axis position.
typedef KagiEvent = ({
  int sourceOrdinal,
  int sourceUtcMs,
  int leg,
  int segment,
  double origin,
  double tip,
});

typedef KagiRetainedLeg = ({KagiEvent tip, int first, int last});

/// Closed market receipt for reinspection across Kagi projections. No
/// synthetic origin/tip or projection-specific ordinal is retained.
typedef KagiRawWitness = ({
  int openUtcMs,
  int closeUtcMs,
  double open,
  double high,
  double low,
  double close
});

/// Fixed absolute reversal (Traditional), from confirmed source closes only.
/// TradingView documents this close-based rule:
/// https://www.tradingview.com/support/solutions/43000502272-learn-to-use-kagi-charts/
/// A missing input interval breaks the path and restarts warm-up. No price,
/// elapsed bars or intrabar execution path is inferred across that boundary.
final class PineCloseKagi {
  PineCloseKagi._(this.tape, this.gaps, this.gapLedger);
  final CausalMarketEventTape<PineChartCandle, KagiEvent> tape;
  final int gaps;
  final PineConfirmedGapLedger gapLedger;

  static const retainedLegLimit = 480;

  /// One x-axis slot per admitted leg. Return the source event span of every
  /// retained leg, never a later extension beyond the supplied prefix.
  List<KagiRetainedLeg> retainedLegs({required int revealedSourceCount}) {
    final legs = <KagiRetainedLeg>[];
    var last = tape.visibleCount(revealedSourceCount) - 1;
    while (last >= 0 && legs.length < retainedLegLimit) {
      final tip = tape.events[last];
      var first = last;
      while (first > 0 && tape.events[first - 1].leg == tip.leg) {
        first--;
      }
      legs.add((tip: tip, first: first, last: last));
      last = first - 1;
    }
    return List.unmodifiable(legs.reversed);
  }

  static KagiRawWitness rawWitness(PineChartCandle bar) => (
        openUtcMs: bar.openUtcMs,
        closeUtcMs: bar.closeUtcMs,
        open: bar.candle.open,
        high: bar.candle.high,
        low: bar.candle.low,
        close: bar.candle.close,
      );

  /// Locate an exact revealed original candle, then require an event from
  /// that candle. Shifting source ordinals are not permission to substitute.
  MarketEventAddress? addressForWitness(KagiRawWitness witness) {
    final closes = tape.source;
    var low = 0, high = closes.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (closes[mid].closeUtcMs < witness.closeUtcMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low == closes.length ||
        !closes[low].confirmed ||
        rawWitness(closes[low]) != witness) return null;
    return tape.addressForSource(
        sourceOrdinal: low,
        sourceUtcMs: witness.closeUtcMs,
        intraSourceOrdinal: 0,
        revealedSourceCount: closes.length);
  }

  static int _units(double price) {
    // Preserve the input decimal exactly when representable on the supported
    // eight-decimal market grid. Do not round onto a guessed exchange tick.
    if (!price.isFinite || price <= 0 || price >= 1e10) {
      throw const FormatException('Kagi price out of exact range');
    }
    final decimal = price.toStringAsFixed(8);
    if (double.parse(decimal) != price) {
      throw const FormatException('Kagi price exceeds eight decimal places');
    }
    return int.parse(decimal.replaceFirst('.', ''));
  }

  factory PineCloseKagi.fromRevealed(
    List<PineChartCandle> source,
    int revealedCount, {
    required double reversal,
  }) =>
      PineCloseKagi._project(source, revealedCount,
          fixedThreshold: _units(reversal));

  /// A closed-price display profile whose reversal threshold is the ATR of
  /// raw, already closed OHLC. The current bar cannot set its own threshold.
  /// Wilder seed/steps round up to units of 1e-8; gaps restart all warm-up.
  factory PineCloseKagi.fromCausalAtr(
    List<PineChartCandle> source,
    int revealedCount, {
    required int length,
  }) {
    if (length < 2 || length > 100) {
      throw const FormatException('Unsupported Kagi ATR length');
    }
    return PineCloseKagi._project(source, revealedCount, atrLength: length);
  }

  /// Causal TradeLab alternative, not TradingView Percentage (LTP).
  /// TradingView applies one latest-price threshold across past bars; here
  /// each evaluation uses only the preceding confirmed close in its segment.
  /// Round up to the existing 1e-8 fixed grid; no exchange tick is inferred.
  factory PineCloseKagi.fromCausalPercentage(
    List<PineChartCandle> source,
    int revealedCount, {
    required int basisPoints,
  }) {
    if (basisPoints < 1 || basisPoints > 10000) {
      throw const FormatException('Unsupported causal Kagi percentage');
    }
    return PineCloseKagi._project(source, revealedCount,
        percentBps: basisPoints);
  }

  static int _percentageThreshold(int rawPrice, int basisPoints) {
    // Exact ceil(rawPrice*bps/10000) without overflowing a full product.
    const denominator = 10000;
    final quotient = rawPrice ~/ denominator;
    final remainder = rawPrice % denominator;
    return quotient * basisPoints +
        (remainder * basisPoints + denominator - 1) ~/ denominator;
  }

  factory PineCloseKagi._project(
      List<PineChartCandle> source, int revealedCount,
      {int? fixedThreshold, int? atrLength, int? percentBps}) {
    if (revealedCount < 0 ||
        revealedCount > source.length ||
        revealedCount > 100000) {
      throw RangeError.value(revealedCount, 'revealedCount');
    }
    final atr = atrLength == null ? null : _CausalKagiAtr(atrLength);
    final market = PineChartPrefix.freeze(source.take(revealedCount));
    final events = <KagiEvent>[];
    final gaps = PineConfirmedGapRecorder();
    var leg = -1, segment = 0, direction = 0;
    int? priorOpen, priorClose, endpoint, previousPrice;
    double? origin, tip;
    var needSeed = true;

    for (final (sourceOrdinal, row) in market.indexed) {
      final open = row.openUtcMs, close = row.closeUtcMs;
      if (open < 0 ||
          close <= open ||
          (priorOpen != null && open <= priorOpen) ||
          (priorClose != null && open < priorClose)) {
        throw const FormatException('Invalid Kagi market time');
      }
      final before = priorClose;
      priorOpen = open;
      priorClose = close;
      // The shared prefix contract allows a partial candle only at the tail.
      // That candle conveys no Kagi move, timestamp marker or gap evidence.
      if (!row.confirmed) break;
      if (before != null && open != before) {
        gaps.observe(before, open);
        if (!needSeed) segment++;
        needSeed = true;
        atr?.reset();
        previousPrice = null;
      }
      final price = row.candle.close;
      final units = _units(price);
      final threshold = percentBps == null
          ? fixedThreshold ?? atr?.prior
          : previousPrice == null
              ? null
              : _percentageThreshold(previousPrice, percentBps);
      previousPrice = units;
      atr?.add(_units(row.candle.high), _units(row.candle.low), units);
      if (threshold == null || threshold == 0) {
        // Warmup bars are not synthetic legs. Their latest observed close
        // seeds the first eligible move, never a previously hidden bar.
        endpoint = units;
        tip = price;
        direction = 0;
        needSeed = false;
        continue;
      }

      if (needSeed) {
        endpoint = units;
        tip = price;
        direction = 0;
        needSeed = false;
        continue;
      }
      final delta = units - endpoint!;
      if (delta == 0) continue;
      final next = delta > 0 ? 1 : -1;
      if (direction != next) {
        if (delta.abs() < threshold) continue;
        leg++;
        origin = tip;
        direction = next;
      }
      tip = price;
      endpoint = units;
      events.add((
        sourceOrdinal: sourceOrdinal,
        sourceUtcMs: close,
        leg: leg,
        segment: segment,
        origin: origin!,
        tip: price,
      ));
    }
    return PineCloseKagi._(
      CausalMarketEventTape<PineChartCandle, KagiEvent>(
        source: market,
        events: events,
        timestampOfSource: (bar) => bar.closeUtcMs,
        sourceOrdinalOf: (event) => event.sourceOrdinal,
        sourceUtcOf: (event) => event.sourceUtcMs,
      ),
      segment,
      gaps.seal(),
    );
  }
}

final class _CausalKagiAtr {
  _CausalKagiAtr(this.length);
  final int length;
  late final BigInt _n = BigInt.from(length);
  int? prior, _previousClose;
  var _seen = 0;
  var _sum = BigInt.zero;

  void reset() {
    prior = _previousClose = null;
    _seen = 0;
    _sum = BigInt.zero;
  }

  int _roundUp(BigInt x) => ((x + _n - BigInt.one) ~/ _n).toInt();

  void add(int high, int low, int close) {
    if (high < low || close < low || close > high) {
      throw const FormatException('Invalid raw Kagi ATR candle');
    }
    final previous = _previousClose;
    int tr = high - low;
    if (previous != null) {
      final above = (high - previous).abs(), below = (low - previous).abs();
      if (above > tr) tr = above;
      if (below > tr) tr = below;
    }
    _previousClose = close;
    final value = BigInt.from(tr);
    final atr = prior;
    if (atr == null) {
      _sum += value;
      if (++_seen == length) prior = _roundUp(_sum);
    } else {
      prior = _roundUp(BigInt.from(atr) * (_n - BigInt.one) + value);
    }
  }
}
