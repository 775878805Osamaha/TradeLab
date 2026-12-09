import '../data/binance_calendar.dart';
import '../data/market_api.dart';
import '../chart/chart_time_gap.dart';
import '../chart/chart_viewport.dart';

/// Translate a historical cursor by the CLOSE time of the last revealed
/// source candle. Never show a wider candle that straddles that cursor.
class ReplayFrameBoundary {
  const ReplayFrameBoundary._();

  static int? requestWindowMs(String frame, {required bool binance}) =>
      ChartTimeGap.nominalMs(frame) ??
      (binance ? BinanceCalendar.windowMs(frame) : null);

  static int? confirmedThrough(
    MarketBar bar,
    String frame, {
    bool binance = false,
  }) {
    if (bar.timestamp <= 0) return null;
    final duration = ChartTimeGap.nominalMs(frame);
    if (duration != null) return bar.timestamp + duration;
    return binance
        ? BinanceCalendar.closeExclusive(bar.timestamp, frame)
        : null;
  }

  /// Keep the chosen candle spacing and an inspected historical time when
  /// its containing target bar is already visible. A history gap returns to
  /// the latest confirmed bar, never a later or synthetic candle.
  static ChartViewport transferViewport(
    ChartViewport viewport, {
    required double plotWidth,
    required List<MarketBar> oldBars,
    required int oldCount,
    required List<MarketBar> newBars,
    required int newCount,
    required int targetDurationMs,
    String? targetFrame,
    bool binance = false,
  }) {
    final latest = viewport.jumpToLatest();
    if (oldCount < 1 ||
        oldCount > oldBars.length ||
        newCount < 1 ||
        newCount > newBars.length ||
        targetDurationMs <= 0) {
      return latest;
    }
    if (viewport.scrollBars <= 0) {
      return latest.pan(
        deltaX: viewport.scrollBars * viewport.barWidth,
        plotWidth: plotWidth,
        candleCount: newCount,
      );
    }
    final oldIndex = viewport.indexAt(
      x: plotWidth / 2,
      plotWidth: plotWidth,
      candleCount: oldCount,
    );
    if (oldIndex == null) return latest;
    final timestamp = oldBars[oldIndex].timestamp;
    var lo = 0, hi = newCount;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (newBars[mid].timestamp <= timestamp) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0) return latest;
    final pivot = newBars[lo - 1];
    final end = targetFrame == null
        ? pivot.timestamp + targetDurationMs
        : confirmedThrough(pivot, targetFrame, binance: binance);
    if (end == null || timestamp >= end) {
      return latest;
    }
    return viewport.remapHistoricalAnchor(
      oldCount: oldCount,
      oldIndex: oldIndex,
      newCount: newCount,
      newIndex: lo - 1,
    );
  }

  static int? cutoff(
    List<MarketBar> verified,
    String frame,
    int through, {
    bool binance = false,
  }) {
    final duration = requestWindowMs(frame, binance: binance);
    if (duration == null || verified.length < 2) return null;
    var lo = 0, hi = verified.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final close = confirmedThrough(verified[mid], frame, binance: binance);
      if (close == null) return null;
      if (close <= through) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0 || lo >= verified.length) return null;
    final previous = verified[lo - 1];
    final close = confirmedThrough(previous, frame, binance: binance);
    final followingClose = confirmedThrough(
      verified[lo],
      frame,
      binance: binance,
    );
    if (close == null || followingClose == null) return null;
    final nextCalendarEnd = BinanceCalendar.closeExclusive(close, frame);
    final gapLimit =
        ChartTimeGap.nominalMs(frame) ??
        (nextCalendarEnd == null ? null : nextCalendarEnd - close);
    if (gapLimit == null) return null;
    // Reject a stale substitute across a large provider coverage gap.
    return through - close < gapLimit ? lo : null;
  }
}
