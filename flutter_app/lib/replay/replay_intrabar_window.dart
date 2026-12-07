import 'dart:math' as math;

import '../data/market_api.dart';
import '../data/tradelab_data.dart';

/// One closed Binance chart bar reconstructed from actual exchange bars at a finer interval.
/// No interpolation, incomplete time window, alternate source or revised
/// OHLC is accepted. Each view exposes only the prefix revealed so far.
class ReplayIntrabarWindow {
  const ReplayIntrabarWindow._(this.parent, this.interval, this._prefixes);

  static const minuteMs = 60000;
  static const _minuteCounts = {
    '1m': 1, '3m': 3, '5m': 5, '15m': 15, '30m': 30, '1h': 60, '4h': 240,
  };

  static List<String> intervalsFor(TradeSymbol symbol, String timeframe) {
    final parentMinutes = _minuteCounts[timeframe];
    if (symbol.source != TradeSource.binance || parentMinutes == null ||
        !const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code)) return const [];
    return List.unmodifiable(_minuteCounts.entries
      .where((e) => e.value < parentMinutes && parentMinutes % e.value == 0)
      .map((e) => e.key));
  }

  final MarketBar parent;
  final String interval;
  final List<TradeCandle> _prefixes;

  int get steps => _prefixes.length;

  TradeCandle? revealed(int updates) => updates > 0 && updates <= steps
    ? _prefixes[updates - 1] : null;

  static Future<ReplayIntrabarWindow> loadBinance({
    required MarketApi api,
    required TradeSymbol symbol,
    required String timeframe,
    required MarketBar parent,
    String interval = '1m',
    DateTime? now,
  }) async {
    if (!intervalsFor(symbol, timeframe).contains(interval)) {
      throw const MarketDataException('فاصل التحديث غير متاح لهذا المصدر أو الفريم.');
    }
    final span = _minuteCounts[timeframe]! * minuteMs;
    final stepMs = _minuteCounts[interval]! * minuteMs;
    final length = span ~/ stepMs;
    final start = parent.timestamp;
    final end = start + span;
    if (start <= 0 || start % span != 0 ||
        end > (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch) {
      throw const MarketDataException('شمعة الشارت غير مكتملة أو خارج حدود الفريم.');
    }
    validateBars([parent]);
    final rows = await api.binanceCandles(
      symbol: symbol.code, timeframe: interval, limit: length,
      before: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
      exactDurationMs: stepMs);
    if (rows.length != length) {
      throw const MarketDataException('بيانات فاصل التحديث لا تغطي الشمعة بالكامل.');
    }
    final prefixes = <TradeCandle>[];
    final open = rows.first.candle.open;
    var high = double.negativeInfinity, low = double.infinity;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.timestamp != start + i * stepMs) {
        throw const MarketDataException('هناك فجوة في بيانات فاصل التحديث.');
      }
      high = math.max(high, row.candle.high);
      low = math.min(low, row.candle.low);
      prefixes.add(TradeCandle(open, high, low, row.candle.close));
    }
    final total = prefixes.last, chart = parent.candle;
    if (total.open != chart.open || total.high != chart.high ||
        total.low != chart.low || total.close != chart.close) {
      throw const MarketDataException('شموع فاصل التحديث لا تطابق أسعار شمعة الشارت.');
    }
    return ReplayIntrabarWindow._(parent, interval, List.unmodifiable(prefixes));
  }
}
