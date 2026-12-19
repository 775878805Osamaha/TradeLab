import '../chart/chart_viewport.dart';
import '../data/tradelab_data.dart';
import 'pine_chart_adapter.dart';

/// Drawing coordinates only. The exact same confirmed raw row must be in
/// both source views, and normalized-looking prices are never substituted.
({int openUtcMs, double price}) pineRawDrawingMagnet(
  ({int openUtcMs, double price}) free, {
  required double pointerY,
  required ChartPriceScale scale,
  required PineChartCandle candle,
  required TradeCandle market,
}) {
  if (!pointerY.isFinite ||
      pointerY < 0 || pointerY >= scale.height ||
      !candle.confirmed ||
      candle.openUtcMs != free.openUtcMs ||
      candle.openUtcMs < 0 ||
      candle.closeUtcMs <= candle.openUtcMs ||
      !identical(candle.candle, market)) return free;
  // Among equal distances, prefer close, then open, then a distinct high or low.
  final values = [market.close, market.open, market.high, market.low];
  if (values.any((v) => !v.isFinite) || market.high < market.low ||
      market.open < market.low || market.open > market.high ||
      market.close < market.low || market.close > market.high) return free;
  var best = double.infinity;
  var price = free.price;
  for (final raw in values) {
    if (scale.usesLogarithmic && raw <= 0) continue;
    final projected = scale.y(raw);
    final distance = (projected - pointerY).abs();
    if (projected >= 0 && projected < scale.height &&
        distance <= 12 && distance < best) {
      best = distance;
      price = raw;
    }
  }
  return (openUtcMs: free.openUtcMs, price: price);
}
