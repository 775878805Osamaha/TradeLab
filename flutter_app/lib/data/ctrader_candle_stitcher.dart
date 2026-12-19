import 'market_api.dart';

/// Merge chronologically verified broker candles without inventing missing
/// minutes or silently replacing historical OHLC from a second response.
/// A broker's market may be closed for many minutes, so a timestamp gap is
/// not itself proof of corrupted data; conflicting overlap *is*.
class CTraderCandleStitcher {
  static const int maxRetainedBars = 200000;
  static List<MarketBar> append(
    List<MarketBar> existing,
    List<MarketBar> recent,
  ) {
    void requireWithinBudget(int count) {
      if (count > maxRetainedBars) {
        throw const MarketDataException(
            'تجاوز التاريخ المحمّل حد الذاكرة. أعد فتح الشارت.');
      }
    }

    requireWithinBudget(existing.length);
    requireWithinBudget(recent.length);
    validateBars(existing);
    validateBars(recent);
    if (existing.isEmpty) return List<MarketBar>.unmodifiable(recent);
    if (recent.isEmpty) return existing;

    final latest = existing.last.timestamp;
    var appendedFrom = recent.length;
    for (var i = 0; i < recent.length; i++) {
      final bar = recent[i];
      if (bar.timestamp > latest) {
        appendedFrom = i;
        break; // Both lists were verified to be strictly chronological.
      }
      // The overlap is normally much shorter than loaded chart history.
      // Find its timestamps without building a full history-sized map.
      var lo = 0;
      var hi = existing.length;
      while (lo < hi) {
        final mid = lo + ((hi - lo) >> 1);
        if (existing[mid].timestamp < bar.timestamp) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo == existing.length || existing[lo].timestamp != bar.timestamp) {
        throw const MarketDataException(
            'تاريخ cTrader غير متصل؛ ظهرت شموع قديمة لم تُحمّل سابقًا.');
      }
      final prior = existing[lo].candle;
      final incoming = bar.candle;
      if (prior.open != incoming.open ||
          prior.high != incoming.high ||
          prior.low != incoming.low ||
          prior.close != incoming.close ||
          prior.sourceVolume != incoming.sourceVolume) {
        throw const MarketDataException(
            'تغيّرت قيم شمعة cTrader تاريخية بين طلبين؛ '
            'أوقفنا التحديث حتى يُراجع المصدر.');
      }
    }
    requireWithinBudget(existing.length + recent.length - appendedFrom);
    return List<MarketBar>.unmodifiable(
        [...existing, ...recent.skip(appendedFrom)]);
  }
}
