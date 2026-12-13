import 'dart:math' as math;

import 'pine_models.dart';

typedef PineEquityPoint = ({
  int timeUtcMs,
  String equity,
  String netProfit,
  String openProfit,
});

/// Statistics from the observed confirmed candle prefix.
typedef PineCloseMetrics = ({
  double amount,
  double? percent,
  int wins,
  int losses,
  int flat,
  double? winRatePercent,
  double? netProfitFactor,
});

/// Offline broker receipts. The account values remain source decimal text;
/// this is a confirmed candle-close report, not an intrabar drawdown estimate.
final class PineStrategyReport {
  PineStrategyReport._({
    required List<PineEquityPoint> equity,
    required List<Map<String, Object?>> fills,
    required List<Map<String, Object?>> closed,
  })  : equity = List.unmodifiable(equity),
        fills = List.unmodifiable(fills),
        closed = List.unmodifiable(closed);

  final List<PineEquityPoint> equity;
  final List<Map<String, Object?>> fills, closed;

  /// Retain the source decimal strings for both observed extremes.
  ({String low, String high}) get observedEquityRange {
    var low = equity.first, high = equity.first;
    var minimum = _finite(low.equity), maximum = minimum;
    for (final point in equity.skip(1)) {
      final value = _finite(point.equity);
      if (value < minimum) {
        minimum = value;
        low = point;
      }
      if (value > maximum) {
        maximum = value;
        high = point;
      }
    }
    return (low: low.equity, high: high.equity);
  }

  /// Drawdown amount at each committed close, not an intrabar estimate.
  Iterable<double> get closeDrawdownAmounts sync* {
    var peak = _finite(equity.first.equity);
    for (final point in equity) {
      final value = _finite(point.equity);
      peak = math.max(peak, value);
      yield _drawdown(peak, value);
    }
  }

  static double _drawdown(double peak, double value) {
    final amount = peak - value;
    if (!amount.isFinite) {
      throw const FormatException('Overflow in close equity drawdown');
    }
    return amount;
  }

  /// Derived from the visible confirmed close prefix only. The first observed
  /// close is the starting peak, not the strategy's unreported initial capital.
  PineCloseMetrics get closeMetrics {
    var peak = _finite(equity.first.equity);
    var maxDrawdown = 0.0;
    double? maxPercent;
    for (final point in equity) {
      final value = _finite(point.equity);
      peak = math.max(peak, value);
      final amount = _drawdown(peak, value);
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
    var winningProfit = 0.0, losingProfit = 0.0;
    for (final row in closed) {
      final profit = _finite(row['net_profit']);
      if (profit > 0) {
        wins++;
        winningProfit += profit;
      } else if (profit < 0) {
        losses++;
        losingProfit -= profit;
      } else {
        flat++;
      }
    }
    // Closed trade net results include fees. No losses means there is no
    // denominator, not that the ratio is zero or infinite.
    final factor = losingProfit > 0 && losingProfit.isFinite
        ? winningProfit / losingProfit
        : null;
    return (
      amount: maxDrawdown,
      percent: maxPercent,
      wins: wins,
      losses: losses,
      flat: flat,
      winRatePercent: closed.isEmpty ? null : wins / closed.length * 100,
      netProfitFactor: factor != null && factor.isFinite ? factor : null,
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
