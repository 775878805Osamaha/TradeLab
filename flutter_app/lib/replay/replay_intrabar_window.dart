import 'dart:math' as math;

import '../data/market_api.dart';
import '../data/tradelab_data.dart';

/// One closed Binance chart bar reconstructed from its actual 1-minute bars.
/// No interpolation, incomplete time window, alternate source or revised
/// OHLC is accepted. Each view exposes only the prefix revealed so far.
class ReplayIntrabarWindow {
  const ReplayIntrabarWindow._(this.parent, this._prefixes);

  static const minuteMs = 60000;
  static const _minuteCounts = {
    '3m': 3, '5m': 5, '15m': 15, '30m': 30, '1h': 60, '4h': 240,
  };

  static bool supports(TradeSymbol symbol, String timeframe) =>
      symbol.source == TradeSource.binance &&
      const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code) &&
      _minuteCounts.containsKey(timeframe);

  final MarketBar parent;
  final List<TradeCandle> _prefixes;

  int get steps => _prefixes.length;

  TradeCandle? revealed(int minutes) => minutes > 0 && minutes <= steps
    ? _prefixes[minutes - 1] : null;

  static Future<ReplayIntrabarWindow> loadBinance({
    required MarketApi api,
    required TradeSymbol symbol,
    required String timeframe,
    required MarketBar parent,
    DateTime? now,
  }) async {
    if (!supports(symbol, timeframe)) {
      throw const MarketDataException('فاصل الدقيقة غير متاح لهذا المصدر أو الفريم.');
    }
    final length = _minuteCounts[timeframe]!;
    final span = length * minuteMs;
    final start = parent.timestamp;
    final end = start + span;
    if (start <= 0 || start % span != 0 ||
        end > (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch) {
      throw const MarketDataException('شمعة الشارت غير مكتملة أو خارج حدود الفريم.');
    }
    validateBars([parent]);
    final rows = await api.binanceCandles(
      symbol: symbol.code, timeframe: '1m', limit: length,
      before: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
      exactDurationMs: minuteMs);
    if (rows.length != length) {
      throw const MarketDataException('تاريخ الدقيقة لا يغطي الشمعة بالكامل.');
    }
    final prefixes = <TradeCandle>[];
    final open = rows.first.candle.open;
    var high = double.negativeInfinity, low = double.infinity;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.timestamp != start + i * minuteMs) {
        throw const MarketDataException('هناك فجوة في شموع الدقيقة؛ لم يتم إنشاء بديل.');
      }
      high = math.max(high, row.candle.high);
      low = math.min(low, row.candle.low);
      prefixes.add(TradeCandle(open, high, low, row.candle.close));
    }
    final total = prefixes.last, chart = parent.candle;
    if (total.open != chart.open || total.high != chart.high ||
        total.low != chart.low || total.close != chart.close) {
      throw const MarketDataException('شموع الدقيقة لا تطابق OHLC لشمعة الشارت.');
    }
    return ReplayIntrabarWindow._(parent, List.unmodifiable(prefixes));
  }
}
