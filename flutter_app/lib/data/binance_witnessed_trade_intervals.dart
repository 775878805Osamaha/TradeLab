import 'binance_trade_range.dart';

typedef BinanceWitnessedTradeInterval = ({
  int startUtcMs,
  int endUtcMs,
  int firstTradeOrdinal,
  int lastTradeOrdinal,
  int boundaryWitnessOrdinal,
  int boundaryWitnessUtcMs,
});

/// Yield populated UTC intervals bracketed on both sides in the same
/// contiguous admitted trade snapshot. The first observation before the
/// start and the first at/after the exclusive end prove no partial buckets
/// at either response edge. No wall-clock assumption closes an interval.
abstract final class BinanceWitnessedTradeIntervals {
  static const supported = [250, 500, 1000, 2000, 5000, 10000];

  static Iterable<BinanceWitnessedTradeInterval> inPrefix(
    BinanceTradeRange snapshot, {
    required int intervalMs,
    required int revealedSourceCount,
  }) sync* {
    if (!supported.contains(intervalMs)) {
      throw ArgumentError.value(intervalMs, 'intervalMs');
    }
    final source = snapshot.trades;
    RangeError.checkValueInInterval(revealedSourceCount, 0, source.length);
    var first = 0;
    for (var i = 1; i < revealedSourceCount; i++) {
      final start = source[first].utcMs ~/ intervalMs * intervalMs;
      if (source[i].utcMs < start + intervalMs) continue;
      if (first > 0 && source[first - 1].utcMs < start) {
        yield (
          startUtcMs: start,
          endUtcMs: start + intervalMs,
          firstTradeOrdinal: first,
          lastTradeOrdinal: i - 1,
          boundaryWitnessOrdinal: i,
          boundaryWitnessUtcMs: source[i].utcMs,
        );
      }
      first = i;
    }
  }
}

/// The upstream admission accepts up to 24 characters including one whole
/// digit and the decimal separator. 22 decimal places preserve the entire
/// bound; base amounts are never converted to floating point for aggregation.
abstract final class BinanceSpotBaseQuantity {
  static const _digits = 22;
  static final _scale = BigInt.from(10).pow(_digits);

  static BigInt fromAdmittedDecimal(String raw) {
    final parts = raw.split('.');
    final fraction = parts.length > 1 ? parts[1] : '';
    return BigInt.parse(parts[0]) * _scale +
        (fraction.isEmpty
            ? BigInt.zero
            : BigInt.parse(fraction.padRight(_digits, '0')));
  }

  static String label(BigInt quantity) =>
      _priceAmount(quantity, _scale, _digits);
}

/// Quote-asset notional = sum of individual price × quantity products.
/// Price is scaled by 1e8 and quantity by 1e22. Never derive quote volume
/// from aggregate base quantity and the last price.
abstract final class BinanceSpotQuoteNotional {
  static const _digits = 30;
  static final _scale = BigInt.from(10).pow(_digits);

  static String label(BigInt quantity) =>
      _priceAmount(quantity, _scale, _digits);
}

String _priceAmount(BigInt quantity, BigInt scale, int digits) {
  final sign = quantity.isNegative ? '-' : '';
  final amount = quantity.abs();
  final whole = amount ~/ scale;
  final fraction = (amount % scale)
      .toString()
      .padLeft(digits, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return fraction.isEmpty ? '$sign$whole' : '$sign$whole.$fraction';
}
