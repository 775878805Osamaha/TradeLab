import 'dart:math' as math;

import 'pine_chart_adapter.dart' show PineChartCandle;
import 'pine_models.dart';

typedef PineEquityPoint = ({
  int timeUtcMs,
  String equity,
  String netProfit,
  String openProfit,
});

typedef PineObservedCloseDelta = ({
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

typedef PineDirectionTotals = ({
  int count,
  int wins,
  int losses,
  int flat,
  String net,
  String winningNet,
  String losingNet,
  double? profitFactor,
});

typedef PineTradeDirectionBreakdown = ({
  PineDirectionTotals all,
  PineDirectionTotals longs,
  PineDirectionTotals shorts,
});

typedef PineFillCostTotals = ({int count, int feeBearing, String fees});

typedef PineClosedFeeAllocation = ({
  int count,
  String entryFees,
  String exitFees,
  String combinedFees,
});

typedef PineExecutionCostAudit = ({
  PineFillCostTotals all,
  PineFillCostTotals? buys,
  PineFillCostTotals? sells,
  PineClosedFeeAllocation? closedAllocation,
});

// The engine emits finite decimal text. Use an integer coefficient and base
// 10 scale so the total equals the receipt rows without binary rounding.
final _directionDecimal = RegExp(r'^(-?)([0-9]+)(?:\.([0-9]+))?(?:[eE]([+-]?[0-9]+))?$');
typedef _DirectionAmount = ({BigInt units, int scale});
_DirectionAmount? _decodeDirectionAmount(Object? raw) {
  if (raw is! String || raw.length > 128) return null;
  final match = _directionDecimal.firstMatch(raw);
  if (match == null || match.end != raw.length) return null;
  final whole = match.group(2)!;
  final fraction = match.group(3) ?? '';
  final exponent = int.tryParse(match.group(4) ?? '0');
  if (exponent == null || exponent.abs() > 384) return null;
  final scale = fraction.length - exponent;
  final units = BigInt.parse('${match.group(1)}$whole$fraction');
  return (units: units, scale: scale);
}

enum PineClosedLedgerDirection { all, long, short }

enum PineClosedLedgerOutcome { all, win, loss, flat }

/// Match only declared native receipt values. An absent direction is allowed
/// in the unfiltered ledger but never recast as long or short.
bool matchesPineClosedLedgerRow(
  Map<String, Object?> row, {
  PineClosedLedgerDirection direction = PineClosedLedgerDirection.all,
  PineClosedLedgerOutcome outcome = PineClosedLedgerOutcome.all,
}) {
  if (direction != PineClosedLedgerDirection.all &&
      row['direction'] != direction.name) {
    return false;
  }
  if (outcome == PineClosedLedgerOutcome.all) return true;
  final units = _decodeDirectionAmount(row['net_profit'])?.units;
  if (units == null) return false;
  return switch (outcome) {
    PineClosedLedgerOutcome.win => units.sign > 0,
    PineClosedLedgerOutcome.loss => units.sign < 0,
    PineClosedLedgerOutcome.flat => units.sign == 0,
    PineClosedLedgerOutcome.all => true,
  };
}

BigInt _directionAtScale(_DirectionAmount x, int scale) =>
    x.units == BigInt.zero ? BigInt.zero : x.units * BigInt.from(10).pow(scale - x.scale);

String _directionText(BigInt value, int scale) {
  final sign = value.isNegative ? '-' : '';
  final digits = value.abs().toString().padLeft(scale + 1, '0');
  if (scale == 0) return '$sign$digits';
  final split = digits.length - scale;
  final fraction = digits.substring(split).replaceFirst(RegExp(r'0+$'), '');
  final whole = digits.substring(0, split);
  return fraction.isEmpty ? '$sign$whole' : '$sign$whole.$fraction';
}

class _DirectionSum {
  BigInt win = BigInt.zero, loss = BigInt.zero;
  int wins = 0, losses = 0, flat = 0;
  void add(BigInt units) {
    if (units.isNegative) {
      loss -= units;
      losses++;
    } else if (units == BigInt.zero) {
      flat++;
    } else {
      win += units;
      wins++;
    }
  }

  PineDirectionTotals finish(int scale) {
    // Scale cancels. Dart's BigInt division yields a floating ratio.
    final ratio = loss == BigInt.zero ? null : win / loss;
    return (
      count: wins + losses + flat,
      wins: wins,
      losses: losses,
      flat: flat,
      net: _directionText(win - loss, scale),
      winningNet: _directionText(win, scale),
      losingNet: _directionText(loss, scale),
      profitFactor: ratio != null && ratio.isFinite ? ratio : null,
    );
  }
}

class _CostSum {
  BigInt units = BigInt.zero;
  int scale = 0;
  void add(_DirectionAmount amount) {
    if (amount.units == BigInt.zero) return;
    if (amount.scale > scale) {
      units *= BigInt.from(10).pow(amount.scale - scale);
      scale = amount.scale;
    }
    units += _directionAtScale(amount, scale);
  }

  String get text => _directionText(units, scale);

  String? average(int count) {
    if (count == 0) return null;
    final outputScale = math.max(8, scale);
    final denominator = BigInt.from(count);
    final magnitude = units.abs() * BigInt.from(10).pow(outputScale - scale);
    var rounded = magnitude ~/ denominator;
    if (magnitude.remainder(denominator) * BigInt.from(2) >= denominator) {
      rounded += BigInt.one;
    }
    return _directionText(units.isNegative ? -rounded : rounded, outputScale);
  }
}

class _FillCostSum {
  final fees = _CostSum();
  int count = 0, feeBearing = 0;
  void add(_DirectionAmount fee) {
    count++;
    if (fee.units != BigInt.zero) feeBearing++;
    fees.add(fee);
  }

  PineFillCostTotals get totals => (
        count: count,
        feeBearing: feeBearing,
        fees: fees.text,
      );
}

/// Local reporting convention. The interpreted script does not set this rate.
const pineReportAnnualBenchmark = 0.02;

typedef PineClosedTradePerformance = ({
  String? averageNetWin,
  String? averageNetLoss,
  String? netPerClosedTrade,
});

/// Counts committed post-fill position observations, not time in market.
typedef PineCloseExposure = ({int longCloses, int shortCloses, int flatCloses});

/// Offline broker receipts. The account values remain source decimal text;
/// this is a confirmed candle-close report, not an intrabar drawdown estimate.
final class PineStrategyReport {
  PineStrategyReport._({
    required List<PineEquityPoint> equity,
    required this.closeExposure,
    required List<Map<String, Object?>> fills,
    required List<Map<String, Object?>> closed,
  })  : equity = List.unmodifiable(equity),
        fills = List.unmodifiable(fills),
        closed = List.unmodifiable(closed);

  final List<PineEquityPoint> equity;

  /// Null if any observed close does not supply an exact position value.
  /// Gaps are not filled and no intrabar holding duration is estimated.
  final PineCloseExposure? closeExposure;
  final List<Map<String, Object?>> fills, closed;
  late final int closedWithoutDirection = closed.where(
    (row) => row['direction'] != 'long' && row['direction'] != 'short',
  ).length;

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

  /// Selected minus reference, using only the native decimal receipt fields.
  /// No return/risk/exposure inference is made about unobserved intervals.
  PineObservedCloseDelta? compareObservedCloses(int reference, int selected) {
    if (reference < 0 || reference >= equity.length ||
        selected < 0 || selected >= equity.length || reference == selected) {
      return null;
    }
    String? difference(String from, String to) {
      final a = _decodeDirectionAmount(from);
      final b = _decodeDirectionAmount(to);
      if (a == null || b == null) return null;
      final scale = math.max(0, math.max(a.scale, b.scale));
      return _directionText(
        _directionAtScale(b, scale) - _directionAtScale(a, scale), scale,
      );
    }

    final a = equity[reference], b = equity[selected];
    final delta = difference(a.equity, b.equity);
    final net = difference(a.netProfit, b.netProfit);
    final open = difference(a.openProfit, b.openProfit);
    if (delta == null || net == null || open == null) return null;
    return (equity: delta, netProfit: net, openProfit: open);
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

  /// Closed trade amounts are already net of engine-accounted fees.
  /// Flat trades enter the all-trade mean, not the win or loss mean.
  /// Divisions round half away from zero to max(8, source scale) places.
  /// Unavailable decimal evidence is never derived from open positions,
  /// inferred directions or sampled equity.
  late final PineClosedTradePerformance? closedTradePerformance =
      _measureClosedTrades();

  PineClosedTradePerformance? _measureClosedTrades() {
    final total = _CostSum(), positive = _CostSum(), negative = _CostSum();
    var wins = 0, losses = 0;
    for (final row in closed) {
      final amount = _decodeDirectionAmount(row['net_profit']);
      if (amount == null) return null;
      total.add(amount);
      if (amount.units.sign > 0) {
        positive.add(amount);
        wins++;
      } else if (amount.units.sign < 0) {
        negative.add(amount);
        losses++;
      }
    }
    return (
      averageNetWin: positive.average(wins),
      averageNetLoss: negative.average(losses),
      netPerClosedTrade: total.average(closed.length),
    );
  }

  /// All/long/short breakdown for the admitted close prefix only. A legacy
  /// receipt with missing direction cannot be recast as all-long or all-short.
  PineTradeDirectionBreakdown? get directionBreakdown {
    final values = <({String side, _DirectionAmount amount})>[];
    var scale = 0;
    for (final row in closed) {
      final side = row['direction'];
      final amount = _decodeDirectionAmount(row['net_profit']);
      if ((side != 'long' && side != 'short') || amount == null) return null;
      scale = math.max(scale, amount.scale);
      values.add((side: side as String, amount: amount));
    }
    final all = _DirectionSum(), longs = _DirectionSum(), shorts = _DirectionSum();
    for (final item in values) {
      final units = _directionAtScale(item.amount, scale);
      all.add(units);
      (item.side == 'long' ? longs : shorts).add(units);
    }
    return (all: all.finish(scale), longs: longs.finish(scale), shorts: shorts.finish(scale));
  }

  /// Each confirmed post-fill fee is counted once. Closed receipt allocations
  /// are a separate view of those costs, never added to the fill total.
  PineExecutionCostAudit? get executionCostAudit {
    final all = _FillCostSum(), buys = _FillCostSum(), sells = _FillCostSum();
    var sideComplete = true;
    for (final fill in fills) {
      final amount = _decodeDirectionAmount(fill['fee']);
      if (amount == null || amount.units.isNegative) return null;
      all.add(amount);
      switch (fill['side']) {
        case 'buy':
          buys.add(amount);
        case 'sell':
          sells.add(amount);
        default:
          sideComplete = false;
      }
    }

    final entry = _CostSum(), exit = _CostSum(), combined = _CostSum();
    var allocationComplete = true;
    for (final trade in closed) {
      final a = _decodeDirectionAmount(trade['entry_fee']);
      final b = _decodeDirectionAmount(trade['exit_fee']);
      if (a == null || b == null || a.units.isNegative || b.units.isNegative) {
        allocationComplete = false;
        break;
      }
      entry.add(a);
      exit.add(b);
      combined
        ..add(a)
        ..add(b);
    }
    return (
      all: all.totals,
      buys: sideComplete ? buys.totals : null,
      sells: sideComplete ? sells.totals : null,
      closedAllocation: allocationComplete
          ? (
              count: closed.length,
              entryFees: entry.text,
              exitFees: exit.text,
              combinedFees: combined.text,
            )
          : null,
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
    var completeExposure = true;
    var longCloses = 0, shortCloses = 0, flatCloses = 0;
    for (final event in result.events) {
      final strategy = event['strategy'];
      if (strategy == null) continue;
      final row = strategy as Map<String, Object?>;
      final post = row['post_fill'] as Map<String, Object?>;
      final time = row['time_close'] as int;
      final position = post['position'];
      final direction = position is Map<String, Object?>
          ? _decodeDirectionAmount(position['quantity_signed'])?.units.sign
          : null;
      if (direction == 1) {
        longCloses++;
      } else if (direction == -1) {
        shortCloses++;
      } else if (position == null && post.containsKey('position')) {
        flatCloses++;
      } else {
        completeExposure = false;
      }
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
        : PineStrategyReport._(
            equity: points,
            fills: fills,
            closed: closed,
            closeExposure: completeExposure
                ? (longCloses: longCloses, shortCloses: shortCloses,
                    flatCloses: flatCloses)
                : null,
          );
  }
}
