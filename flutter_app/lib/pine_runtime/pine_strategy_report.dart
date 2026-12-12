import 'dart:math' as math;

import 'pine_models.dart';

typedef PineEquityPoint = ({
  int timeUtcMs,
  String equity,
  String netProfit,
  String openProfit,
});

/// Offline broker receipts. The account values remain source decimal text;
/// this is a confirmed candle-close report, not an intrabar drawdown estimate.
final class PineStrategyReport {
  PineStrategyReport._({
    required List<PineEquityPoint> equity,
    required List<Map<String, Object?>> fills,
    required List<Map<String, Object?>> closed,
  }) : equity = List.unmodifiable(equity),
       fills = List.unmodifiable(fills),
       closed = List.unmodifiable(closed);

  final List<PineEquityPoint> equity;
  final List<Map<String, Object?>> fills, closed;

  /// Derived from the visible confirmed close prefix only. The first observed
  /// close is the starting peak, not the strategy's unreported initial capital.
  ({double amount, double? percent, int wins, int losses, int flat})
  get closeMetrics {
    var peak = _finite(equity.first.equity);
    var maxDrawdown = 0.0;
    double? maxPercent;
    for (final point in equity) {
      final value = _finite(point.equity);
      peak = math.max(peak, value);
      final amount = peak - value;
      if (!amount.isFinite) {
        throw const FormatException('Overflow in close equity drawdown');
      }
      maxDrawdown = math.max(maxDrawdown, amount);
      if (peak > 0) {
        final percent = amount / peak * 100;
        if (!percent.isFinite) {
          throw const FormatException('Overflow in close equity drawdown rate');
        }
        maxPercent = math.max(maxPercent ?? 0.0, percent);
      }
    }
    var wins = 0, losses = 0, flat = 0;
    for (final row in closed) {
      final profit = _finite(row['net_profit']);
      if (profit > 0) {
        wins++;
      } else if (profit < 0) {
        losses++;
      } else {
        flat++;
      }
    }
    return (
      amount: maxDrawdown,
      percent: maxPercent,
      wins: wins,
      losses: losses,
      flat: flat,
    );
  }

  static double _finite(Object? value) {
    final parsed = value is String ? double.tryParse(value) : null;
    if (parsed == null || !parsed.isFinite) {
      throw const FormatException('Invalid strategy decimal');
    }
    return parsed;
  }

  static PineStrategyReport? fromResult(PineResult result) {
    final points = <PineEquityPoint>[];
    final fills = <Map<String, Object?>>[];
    final closed = <Map<String, Object?>>[];
    for (final event in result.events) {
      final strategy = event['strategy'];
      if (strategy == null) continue;
      final row = strategy as Map<String, Object?>;
      final post = row['post_fill'] as Map<String, Object?>;
      final time = row['time_close'] as int;
      if (points.isNotEmpty && time <= points.last.timeUtcMs) {
        throw const FormatException('Unordered confirmed strategy receipts');
      }
      for (final key in ['equity', 'netprofit', 'openprofit']) {
        _finite(post[key]);
      }
      points.add((
        timeUtcMs: time,
        equity: post['equity'] as String,
        netProfit: post['netprofit'] as String,
        openProfit: post['openprofit'] as String,
      ));
      fills.addAll((post['fills'] as List).cast<Map<String, Object?>>());
      closed.addAll((post['new_closed'] as List).cast<Map<String, Object?>>());
      for (final fill in (post['fills'] as List).cast<Map<String, Object?>>()) {
        for (final key in ['quantity', 'price', 'fee']) {
          _finite(fill[key]);
        }
      }
      for (final trade
          in (post['new_closed'] as List).cast<Map<String, Object?>>()) {
        for (final key in [
          'quantity',
          'entry_price',
          'exit_price',
          'net_profit',
        ]) {
          _finite(trade[key]);
        }
      }
      if (post['closed_count'] != closed.length) {
        throw const FormatException('Strategy receipt prefix is incomplete');
      }
    }
    return points.isEmpty
        ? null
        : PineStrategyReport._(equity: points, fills: fills, closed: closed);
  }
}
