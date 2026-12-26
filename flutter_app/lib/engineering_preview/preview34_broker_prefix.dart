import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_models.dart';

/// Checks that a broker receipt is tied to the exact visible, confirmed
/// candle prefix before Preview 34 exposes its ledger or financial totals.
void verifyPreview34BrokerPrefix(
  PineResult result,
  List<PineChartCandle> candles,
) {
  final mode = result.cursor['mode'];
  if ((mode != PineMode.historical.name && mode != PineMode.replay.name) ||
      candles.isEmpty ||
      result.events.length != candles.length ||
      result.cursor['updates'] != candles.length ||
      result.cursor['bar_index'] != candles.length - 1 ||
      result.cursor['confirmed'] != true ||
      result.cursor['last_committed_open_ms'] != candles.last.openUtcMs) {
    throw const FormatException('Unverified broker prefix');
  }

  const maxDate = 8640000000000000;
  for (var i = 0; i < candles.length; i++) {
    final candle = candles[i];
    final event = result.events[i];
    final tick = event['tick'];
    final receipt = event['strategy'];
    if (!candle.confirmed ||
        candle.openUtcMs < 0 ||
        candle.closeUtcMs <= candle.openUtcMs ||
        candle.closeUtcMs > maxDate ||
        (i > 0 && candles[i - 1].closeUtcMs > candle.openUtcMs) ||
        event['time'] != candle.openUtcMs ||
        event['time_close'] != candle.closeUtcMs ||
        tick is! Map<String, Object?> ||
        tick['bar_index'] != i ||
        tick['confirmed'] != true ||
        receipt is! Map<String, Object?> ||
        receipt['time'] != candle.openUtcMs ||
        receipt['time_close'] != candle.closeUtcMs) {
      throw const FormatException('Broker receipt does not match its candle');
    }
    final post = receipt['post_fill'];
    if (post is! Map<String, Object?>) {
      throw const FormatException('Missing post-fill receipt');
    }
    final fills = post['fills'], closed = post['new_closed'];
    if (fills is! List || closed is! List) {
      throw const FormatException('Missing broker rows');
    }
    for (final fill in fills) {
      if (fill is! Map<String, Object?> ||
          fill['filled_bar'] is! int ||
          fill['filled_bar'] != i ||
          !_atOrBefore(fill['submitted_bar'], i)) {
        throw const FormatException('Order fill is outside its receipt bar');
      }
    }
    for (final trade in closed) {
      if (trade is! Map<String, Object?> ||
          trade['exit_bar'] is! int ||
          trade['exit_bar'] != i ||
          !_atOrBefore(trade['entry_bar'], i)) {
        throw const FormatException('Closed trade is outside its receipt bar');
      }
    }
  }
}

bool _atOrBefore(Object? raw, int limit) =>
    raw is int && raw >= 0 && raw <= limit;
