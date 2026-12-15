import '../data/causal_market_event_tape.dart';
import 'pine_chart_adapter.dart';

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

/// Fixed absolute reversal (Traditional), from confirmed source closes only.
/// TradingView documents this close-based rule:
/// https://www.tradingview.com/support/solutions/43000502272-learn-to-use-kagi-charts/
/// A missing input interval breaks the path and restarts warm-up. No price,
/// elapsed bars or intrabar execution path is inferred across that boundary.
final class PineCloseKagi {
  PineCloseKagi._(this.tape, this.gaps);
  final CausalMarketEventTape<PineChartCandle, KagiEvent> tape;
  final int gaps;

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
  }) {
    if (revealedCount < 0 ||
        revealedCount > source.length ||
        revealedCount > 100000) {
      throw RangeError.value(revealedCount, 'revealedCount');
    }
    final threshold = _units(reversal);
    final market = PineChartPrefix.freeze(source.take(revealedCount));
    final events = <KagiEvent>[];
    var leg = -1, segment = 0, direction = 0;
    int? priorOpen, priorClose, endpoint;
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
      final gap = priorClose != null && open != priorClose;
      priorOpen = open;
      priorClose = close;
      // The shared prefix contract allows a partial candle only at the tail.
      // That candle conveys no Kagi move, timestamp marker or gap evidence.
      if (!row.confirmed) break;
      if (gap) {
        if (!needSeed) segment++;
        needSeed = true;
      }
      final price = row.candle.close;
      final units = _units(price);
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
    );
  }
}
