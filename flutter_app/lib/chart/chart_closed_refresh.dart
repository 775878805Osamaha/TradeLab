import '../data/market_api.dart';
import '../data/ctrader_candle_stitcher.dart';

/// Closed-bar refresh only. A response must preserve historical identity;
/// an overlapping page is required for bounded Binance and cTrader
/// responses to avoid silently jumping over an unreturned history window.
class ChartRefreshIntegrityException implements Exception {
  const ChartRefreshIntegrityException(this.message);
  final String message;
}

class ChartClosedRefresh {
  static List<MarketBar> append(List<MarketBar> existing,
      List<MarketBar> recent, {required bool requireOverlap}) {
    if (recent.isEmpty) return existing;
    if (requireOverlap && existing.isNotEmpty &&
        recent.last.timestamp > existing.last.timestamp &&
        !recent.any((b) => b.timestamp == existing.last.timestamp)) {
      throw const ChartRefreshIntegrityException(
        'توجد فجوة بين آخر شمعة محملة ونافذة المصدر. أعد تحميل التاريخ للتحقق.');
    }
    // Bounded APIs can return history preceding the locally loaded window.
    // Ignore that prefix only; never insert missing bars inside the window.
    final relevant = existing.isEmpty ? recent :
      recent.where((b) => b.timestamp >= existing.first.timestamp).toList();
    try {
      return CTraderCandleStitcher.append(existing, relevant);
    } on MarketDataException {
      throw const ChartRefreshIntegrityException(
        'تعارض في الشموع المغلقة أو تجاوز حد التاريخ. أعد تحميل التاريخ للتحقق.');
    }
  }
}

/// Network failures retry with bounded backoff. Integrity failures are
/// latched until an explicit full history reload, not retried blindly.
class ChartRefreshState {
  int failures = 0;
  bool blocked = false;
  String? message;
  DateTime? retryAt;
  DateTime? verifiedAt;

  bool canAttempt(DateTime now) =>
    !blocked && (retryAt == null || !now.isBefore(retryAt!));

  void succeeded(DateTime now) {
    failures = 0; blocked = false; message = null;
    retryAt = null; verifiedAt = now;
  }

  void failed(DateTime now, String reason, {bool integrity = false}) {
    failures++;
    message = reason;
    blocked = integrity;
    final seconds = failures <= 1 ? 30 : failures == 2 ? 60 :
      failures == 3 ? 120 : 240;
    retryAt = integrity ? null : now.add(Duration(seconds: seconds));
  }

  void reset() {
    failures = 0; blocked = false; message = null;
    retryAt = null; verifiedAt = null;
  }
}
