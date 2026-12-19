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
  /// Recover missing broker pages before append. A bounded query after
  /// suspension can omit the old boundary despite returning valid OHLC.
  /// Never change an existing index or publish a partly recovered suffix.
  static Future<List<MarketBar>> recoverRecent(List<MarketBar> existing,
      List<MarketBar> recent, {
      required Future<List<MarketBar>> Function(int beforeMs) olderPage,
      int maxPages=8, int verifiedEmptyWindowMs=0}) async {
    void checkBudget(int count) {
      if (count > CTraderCandleStitcher.maxRetainedBars) {
        throw const ChartRefreshIntegrityException(
          'تجاوز التاريخ المحمّل حد الذاكرة. أعد فتح الشارت.');
      }
    }
    checkBudget(existing.length);
    checkBudget(recent.length);
    validateBars(existing);
    validateBars(recent);
    // Provider response buffers are not owned by the chart. Keep the rows
    // accepted here stable across subsequent asynchronous page requests.
    final newest = List<MarketBar>.unmodifiable(recent);
    if(existing.isEmpty)return newest;
    if(recent.isEmpty){
      throw const MarketDataException('لم يُرجع مصدر السوق شموعًا للتحقق من استمرارية التاريخ.');
    }
    final boundary=existing.last.timestamp;
    if(recent.last.timestamp<boundary){
      throw const ChartRefreshIntegrityException('أعاد مصدر السوق تاريخًا أقدم من آخر شمعة معروضة.');
    }
    var pages=0;
    var oldest=newest;
    var count=recent.length;
    // Keep the bounded source pages separate until continuity is proven.
    // Flatten once, rather than copying the whole suffix on each page.
    final newestFirst=<List<MarketBar>>[newest];
    var before=oldest.first.timestamp-1;
    while(oldest.first.timestamp>boundary&&pages<maxPages&&before>=boundary){
      final older=await olderPage(before);
      pages++;
      checkBudget(count+older.length);
      validateBars(older);
      if(older.isEmpty){
        if(verifiedEmptyWindowMs<=0)break;
        before-=verifiedEmptyWindowMs+1;
        continue;
      }
      if(older.last.timestamp>before)break;
      final page = List<MarketBar>.unmodifiable(older);
      newestFirst.add(page);
      count+=older.length;
      oldest=page;
      before=older.first.timestamp-1;
    }
    if(!oldest.any((bar)=>bar.timestamp==boundary)){
      throw const ChartRefreshIntegrityException(
        'تعذر استكمال الفترة بين الشموع المحفوظة والجديدة. لم تُدمج البيانات المنفصلة.');
    }
    if (newestFirst.length == 1) return newest;
    return List<MarketBar>.unmodifiable(newestFirst.reversed.expand((page)=>page));
  }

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
