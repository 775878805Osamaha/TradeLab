import 'dart:math' as math;

import '../data/market_api.dart';
import '../data/tradelab_data.dart';

/// One closed Binance chart bar reconstructed from actual exchange bars at a finer interval.
/// No interpolation, incomplete time window, alternate source or revised
/// OHLC is accepted. Each view exposes only the prefix revealed so far.
class ReplayIntrabarWindow {
  const ReplayIntrabarWindow._(this.parent, this.interval, this._prefixes);

  static const minuteMs = 60000;
  static const _dayMs = Duration.millisecondsPerDay;
  static const _minuteCounts = {
    '1m': 1,
    '3m': 3,
    '5m': 5,
    '15m': 15,
    '30m': 30,
    '1h': 60,
    '4h': 240,
    '1D': 1440,
  };

  static List<String> intervalsFor(TradeSymbol symbol, String timeframe) {
    if (symbol.source != TradeSource.binance ||
        !const {'BTCUSDT', 'ETHUSDT'}.contains(symbol.code)) {
      return const [];
    }
    // TradingView's weekly and monthly update interval is one day.
    if (timeframe == '1W' || timeframe == '1M') return const ['1D'];
    final parentMinutes = _minuteCounts[timeframe];
    if (parentMinutes == null) return const [];
    return List.unmodifiable(
      _minuteCounts.entries
          .where((e) => e.value < parentMinutes && parentMinutes % e.value == 0)
          .map((e) => e.key),
    );
  }

  final MarketBar parent;
  final String interval;
  final List<TradeCandle> _prefixes;

  int get steps => _prefixes.length;

  TradeCandle? revealed(int updates) =>
      updates > 0 && updates <= steps ? _prefixes[updates - 1] : null;

  /// Exclusive close of an aligned Binance UTC chart bar.
  /// Spot weeks start Monday. Months follow the calendar, not a 30-day span.
  static int? _chartEnd(int start, String timeframe) {
    if (start <= 0) return null;
    if (timeframe == '1W' || timeframe == '1M') {
      if (start % _dayMs != 0) return null;
      final date = DateTime.fromMillisecondsSinceEpoch(start, isUtc: true);
      if (timeframe == '1W') {
        return date.weekday == DateTime.monday ? start + 7 * _dayMs : null;
      }
      return date.day == 1
          ? DateTime.utc(date.year, date.month + 1).millisecondsSinceEpoch
          : null;
    }
    final span = _minuteCounts[timeframe]! * minuteMs;
    return start % span == 0 ? start + span : null;
  }

  static Future<ReplayIntrabarWindow> loadBinance({
    required MarketApi api,
    required TradeSymbol symbol,
    required String timeframe,
    required MarketBar parent,
    int? previousChartTimestamp,
    String interval = '1m',
    DateTime? now,
  }) async {
    if (!intervalsFor(symbol, timeframe).contains(interval)) {
      throw const MarketDataException(
        'فاصل التحديث غير متاح لهذا المصدر أو الفريم.',
      );
    }
    final start = parent.timestamp;
    final end = _chartEnd(start, timeframe);
    if (end == null ||
        end > (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch) {
      throw const MarketDataException(
        'شمعة الشارت غير مكتملة أو خارج حدود الفريم.',
      );
    }
    if (previousChartTimestamp != null &&
        _chartEnd(previousChartTimestamp, timeframe) != start) {
      throw const MarketDataException('هناك فجوة بين شمعتين على الشارت.');
    }
    final stepMs = _minuteCounts[interval]! * minuteMs;
    final length = (end - start) ~/ stepMs;
    validateBars([parent]);
    final prefixes = <TradeCandle>[];
    double? open;
    var high = double.negativeInfinity, low = double.infinity;
    // The Spot API caps each request at 1,000 klines. Request UTC-aligned
    // consecutive windows; for 1m inside a day these are 1,000 + 440.
    // Publish no prefixes until every page and the merged parent are verified.
    const maxKlinesPerRequest = 1000;
    for (var from = 0; from < length; from += maxKlinesPerRequest) {
      final count = math.min(maxKlinesPerRequest, length - from);
      final pageEnd = start + (from + count) * stepMs;
      final rows = await api.binanceCandles(
        symbol: symbol.code,
        timeframe: interval,
        limit: count,
        before: DateTime.fromMillisecondsSinceEpoch(pageEnd, isUtc: true),
        exactDurationMs: stepMs,
      );
      if (rows.length != count) {
        throw const MarketDataException(
          'بيانات فاصل التحديث لا تغطي الشمعة بالكامل.',
        );
      }
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        if (row.timestamp != start + (from + i) * stepMs) {
          throw const MarketDataException('هناك فجوة في بيانات فاصل التحديث.');
        }
        open ??= row.candle.open;
        high = math.max(high, row.candle.high);
        low = math.min(low, row.candle.low);
        prefixes.add(TradeCandle(open, high, low, row.candle.close));
      }
    }
    final total = prefixes.last, chart = parent.candle;
    if (total.open != chart.open ||
        total.high != chart.high ||
        total.low != chart.low ||
        total.close != chart.close) {
      throw const MarketDataException(
        'شموع فاصل التحديث لا تطابق أسعار شمعة الشارت.',
      );
    }
    return ReplayIntrabarWindow._(
      parent,
      interval,
      List.unmodifiable(prefixes),
    );
  }
}
