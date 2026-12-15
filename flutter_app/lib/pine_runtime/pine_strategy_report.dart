import 'dart:math' as math;

import 'pine_chart_adapter.dart' show PineChartCandle;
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

typedef PineMonthlyRisk = ({
  int count,
  int firstUtcMs,
  int endUtcMs,
  double? sharpe,
  double? sortino,
});

/// Local reporting convention. The interpreted script does not set this rate.
const pineReportAnnualBenchmark = 0.02;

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

  /// Each return uses two witnessed UTC month boundaries and consecutive
  /// confirmed candles between them. Starting/ending partial months, gaps,
  /// and nonpositive equity never become observations. Gaps reset the run
  /// instead of silently concatenating nonconsecutive months. The last
  /// completed consecutive window remains valid during an incomplete tail.
  PineMonthlyRisk? monthlyRisk(List<PineChartCandle> candles) {
    if (candles.length != equity.length || equity.length < 3) return null;
    const maxDate = 8640000000000000;
    const rate = pineReportAnnualBenchmark / 12;
    int? spanStart, boundary;
    PineMonthlyRisk? latestCompleted;
    var previousClose = -1, count = 0;
    double? ratio(double excess, double variance) {
      if (variance <= 0) return null;
      final answer = excess / math.sqrt(variance);
      return answer.isFinite ? answer : null;
    }

    var boundaryEquity = 0.0, mean = 0.0, m2 = 0.0, downside2 = 0.0;
    for (var i = 0; i < equity.length; i++) {
      final candle = candles[i];
      final point = equity[i];
      if (!candle.confirmed ||
          candle.openUtcMs < 0 ||
          candle.closeUtcMs <= candle.openUtcMs ||
          candle.closeUtcMs != point.timeUtcMs ||
          candle.closeUtcMs > maxDate ||
          candle.openUtcMs < previousClose) {
        return null;
      }
      if (i > 0 && candle.openUtcMs != previousClose) {
        boundary = spanStart = null;
        count = 0;
        mean = m2 = downside2 = 0;
      }
      previousClose = candle.closeUtcMs;
      final value = _finite(point.equity);
      if (value <= 0) {
        boundary = spanStart = null;
        count = 0;
        mean = m2 = downside2 = 0;
        continue;
      }
      if (point.timeUtcMs % Duration.millisecondsPerDay != 0) continue;
      final t =
          DateTime.fromMillisecondsSinceEpoch(point.timeUtcMs, isUtc: true);
      if (t.day != 1) continue;
      if (boundary case final lastBoundary?) {
        final last =
            DateTime.fromMillisecondsSinceEpoch(lastBoundary, isUtc: true);
        if (DateTime.utc(last.year, last.month + 1).millisecondsSinceEpoch !=
            point.timeUtcMs) {
          count = 0;
          spanStart = null;
          mean = m2 = downside2 = 0;
        } else {
          final valueReturn = (value - boundaryEquity) / boundaryEquity;
          if (!valueReturn.isFinite) return null;
          spanStart ??= lastBoundary;
          count++;
          final delta = valueReturn - mean;
          mean += delta / count;
          m2 += delta * (valueReturn - mean);
          final downside = math.min(0.0, valueReturn - rate);
          downside2 += downside * downside;
          if (!m2.isFinite || !downside2.isFinite) return null;
          if (count >= 2) {
            final excess = mean - rate;
            latestCompleted = (
              count: count,
              firstUtcMs: spanStart,
              endUtcMs: point.timeUtcMs,
              sharpe: ratio(excess, m2 / count),
              sortino: ratio(excess, downside2 / count),
            );
          }
        }
      }
      boundary = point.timeUtcMs;
      boundaryEquity = value;
    }
    return latestCompleted;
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
