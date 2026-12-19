import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_closed_candles.dart';

/// One bounded market window: prepend only verified closed, ordered rows and
/// retain the existing row objects at the visible historical edge. When full,
/// evict exactly the number needed from the uninspected circular-buffer tail.
List<PineChartCandle> prependPreview34History({
  required List<PineChartCandle> current,
  required List<PineChartCandle> older,
  required int durationMs,
  // Only use for account-verified cTrader sessions; no bars are invented
  // for outages, weekend closures or gaps in the broker chronology.
  bool allowClosedSessionGaps = false,
}) {
  if (durationMs <= 0 ||
      current.isEmpty ||
      current.length > preview34ClosedCandleLimit ||
      older.isEmpty ||
      older.length > preview34HistoryPageSize ||
      older.last.closeUtcMs > current.first.openUtcMs ||
      (!allowClosedSessionGaps &&
          older.last.closeUtcMs != current.first.openUtcMs)) {
    throw const FormatException('Invalid adjacent historical window');
  }
  void verify(List<PineChartCandle> page) {
    int? priorClose;
    for (final row in page) {
      if (!row.confirmed ||
          row.openUtcMs < 0 ||
          row.openUtcMs % durationMs != 0 ||
          row.closeUtcMs != row.openUtcMs + durationMs ||
          (priorClose != null &&
              (row.openUtcMs < priorClose ||
                  (!allowClosedSessionGaps && row.openUtcMs != priorClose)))) {
        throw const FormatException('Invalid closed historical candle');
      }
      priorClose = row.closeUtcMs;
    }
  }

  verify(older);
  verify(current);
  return List.unmodifiable([
    ...older,
    ...current.take(preview34ClosedCandleLimit - older.length),
  ]);
}
