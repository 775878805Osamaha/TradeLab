import '../data/market_api.dart';
import '../chart/chart_time_gap.dart';

/// Translate a historical cursor by the CLOSE time of the last revealed
/// source candle. Never show a wider candle that straddles that cursor.
class ReplayFrameBoundary {
  const ReplayFrameBoundary._();

  static int? confirmedThrough(MarketBar bar, String frame) {
    final duration = ChartTimeGap.nominalMs(frame);
    if (duration == null || bar.timestamp <= 0) return null;
    return bar.timestamp + duration;
  }

  static int? cutoff(List<MarketBar> verified, String frame, int through) {
    final duration = ChartTimeGap.nominalMs(frame);
    if (duration == null || verified.length < 2) return null;
    var lo = 0, hi = verified.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (verified[mid].timestamp + duration <= through) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0 || lo >= verified.length) return null;
    final close = verified[lo - 1].timestamp + duration;
    // Reject a stale substitute across a large provider coverage gap.
    return through - close < duration ? lo : null;
  }
}
