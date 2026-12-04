import 'dart:math' as math;
import 'dart:collection';

import '../data/tradelab_data.dart';
import 'chart_indicator_library.dart';
import 'pine_subset_program.dart';
import 'pine_v6_language_runtime.dart';
import 'pine_indicator_seed_candidates.dart';
import 'pine_runtime_core.dart';

/// Exact source-indexed indicator output; unsupported scripts never reach it.
class ChartIndicatorPlot {
  const ChartIndicatorPlot(this.title, this.values,
      {this.histogram = false, this.argbColor, this.width = 2});
  final String title;
  final List<double?> values;
  final bool histogram;
  final int? argbColor;
  final int width;
}

class ChartIndicatorOutput {
  const ChartIndicatorOutput(this.indicator, this.plots);
  final ChartIndicatorDefinition indicator;
  final List<ChartIndicatorPlot> plots;
}

/// Cache one immutable broker/Replay prefix per chart. Gestures only read
/// viewport slices. A source identity or cutoff change resets cached values.
class ChartIndicatorSeriesCache {
  List<TradeCandle>? _source;
  int? _length;
  // Keep enough for all eight active studies and recent parameter edits,
  // but never retain unbounded full-history arrays during settings changes.
  static const maxCachedStudies = 16;
  final _outputs = LinkedHashMap<ChartIndicatorDefinition, ChartIndicatorOutput>();

  ChartIndicatorOutput get(
      List<TradeCandle> candles, ChartIndicatorDefinition indicator) {
    if (!identical(candles, _source) || _length != candles.length) {
      _source = candles;
      _length = candles.length;
      _outputs.clear();
    }
    final cached = _outputs.remove(indicator);
    if (cached != null) {
      _outputs[indicator] = cached;
      return cached;
    }
    final output = ChartIndicatorEngine.compute(candles, indicator);
    _outputs[indicator] = output;
    if (_outputs.length > maxCachedStudies) {
      _outputs.remove(_outputs.keys.first);
    }
    return output;
  }

  void clear() {
    _source = null;
    _length = null;
    _outputs.clear();
  }
}

/// Genuine close/OHLC calculations. This is NOT arbitrary Pine execution.
/// EMA: first close seed, alpha 2/(period+1).
/// BB: SMA basis, population deviation *2.
/// RSI: Wilder average gain/loss, period-delta initial SMA.
/// MACD: V2-verified SMA-seeded EMA(12)-EMA(26), EMA(9) signal.
/// ATR: Wilder RMA of true range, first-period SMA seed.
class ChartIndicatorEngine {
  const ChartIndicatorEngine._();

  static List<double?> ema(List<double> source, int period) {
    final output = List<double?>.filled(source.length, null);
    if (period < 1 || period > 500 || source.isEmpty) return output;
    final alpha = 2.0 / (period + 1);
    var last = source.first;
    output[0] = last;
    for (var i = 1; i < source.length; i++) {
      last = alpha * source[i] + (1 - alpha) * last;
      output[i] = last;
    }
    return output;
  }

  static List<double?> _sma(List<double> close, int period) {
    final output = List<double?>.filled(close.length, null);
    var sum = 0.0;
    for (var i = 0; i < close.length; i++) {
      sum += close[i];
      if (i >= period) sum -= close[i - period];
      // TradingView ta.sma emits na until a full period of closes.
      if (i >= period - 1) output[i] = sum / period;
    }
    return output;
  }

  static List<ChartIndicatorPlot> _bollinger(
      List<double> close, int period) {
    final basis = List<double?>.filled(close.length, null);
    final high = List<double?>.filled(close.length, null);
    final low = List<double?>.filled(close.length, null);
    final window = _RollingMoments(period);
    for (var i = 0; i < close.length; i++) {
      window.add(close[i]);
      if (i < period - 1) continue;
      final moments = window.moments;
      final middle = moments.mean;
      final variance = math.max(0.0, moments.m2 / moments.count);
      final deviation = 2 * math.sqrt(variance);
      basis[i] = middle;
      high[i] = middle + deviation;
      low[i] = middle - deviation;
    }
    return [
      ChartIndicatorPlot('Basis', basis),
      ChartIndicatorPlot('Upper', high),
      ChartIndicatorPlot('Lower', low),
    ];
  }

  static List<double?> _rsi(List<double> close, int period) {
    final result = List<double?>.filled(close.length, null);
    if (close.length <= period) return result;
    var upSum = 0.0;
    var downSum = 0.0;
    for (var i = 1; i <= period; i++) {
      final change = close[i] - close[i - 1];
      upSum += math.max(0, change);
      downSum += math.max(0, -change);
    }
    var averageUp = upSum / period;
    var averageDown = downSum / period;
    double value() {
      if (averageDown == 0) {
        // The built-in TradingView RSI resolves a zero loss average to
        // 100, including the fully flat 0/0 case. Returning 50 here
        // silently disagrees with the standard built-in Pine script.
        return 100.0;
      }
      if (averageUp == 0) return 0.0;
      return 100 - 100 / (1 + averageUp / averageDown);
    }
    result[period] = value();
    for (var i = period + 1; i < close.length; i++) {
      final change = close[i] - close[i - 1];
      averageUp = (averageUp * (period - 1) + math.max(0, change)) / period;
      averageDown =
          (averageDown * (period - 1) + math.max(0, -change)) / period;
      result[i] = value();
    }
    return result;
  }

  /// The actual TVC:GOLD V2 TradingView capture verifies SMA-seeded
  /// EMA(12), EMA(26), then EMA(9) of the available MACD line. Keep
  /// standalone EMA/legacy Pine semantics unchanged. No oracle values
  /// enter the calculation, and unavailable samples stay null.
  static List<double?> _macdSeededEma(List<double?> source, int period) {
    final output = List<double?>.filled(source.length, null);
    var sum = 0.0;
    var count = 0;
    double? previous;
    final alpha = 2.0 / (period + 1);
    for (var i = 0; i < source.length; i++) {
      final value = source[i];
      if (value == null) continue;
      if (previous == null) {
        sum += value;
        if (++count == period) previous = sum / period;
      } else {
        previous = alpha * value + (1 - alpha) * previous;
      }
      output[i] = previous;
    }
    return output;
  }

  static List<ChartIndicatorPlot> _macd(List<double> close, int fastLength,
      int slowLength, int signalLength) {
    final fast = _macdSeededEma(close, fastLength);
    final slow = _macdSeededEma(close, slowLength);
    final macd = List<double?>.generate(close.length, (i) =>
      fast[i] == null || slow[i] == null ? null : fast[i]! - slow[i]!);
    final signal = _macdSeededEma(macd, signalLength);
    final histogram = List<double?>.generate(close.length, (i) =>
      macd[i] == null || signal[i] == null ? null : macd[i]! - signal[i]!);
    return [
      ChartIndicatorPlot('MACD', macd),
      ChartIndicatorPlot('Signal', signal),
      ChartIndicatorPlot('Histogram', histogram, histogram: true),
    ];
  }


  /// TradingView ROC: 100*(currentClose / close[period] - 1).
  /// Do not invent a rate when the real historical denominator is zero.
  static List<double?> _roc(List<double> close, int period) {
    final result = List<double?>.filled(close.length, null);
    for (var i = period; i < close.length; i++) {
      final previous = close[i - period];
      if (previous == 0) continue;
      final value = 100 * (close[i] - previous) / previous;
      if (value.isFinite) result[i] = value;
    }
    return result;
  }

  /// The built-in TradingView Stochastic is:
  /// rawK = 100*(close - lowest(low,periodK)) /
  ///                 (highest(high,periodK)-lowest(low,periodK));
  /// K = SMA(rawK, 3), D = SMA(K, 3).
  /// Monotonic deques compute extremes O(source length), even with
  /// large user-selected lengths (up to 500) and 100k+ real bars.
  static List<ChartIndicatorPlot> _stochastic(
      List<TradeCandle> candles, int period) {
    final smoothK = List<double?>.filled(candles.length, null);
    final smoothD = List<double?>.filled(candles.length, null);
    final highIndices = ListQueue<int>();
    final lowIndices = ListQueue<int>();
    var rawSum = 0.0;
    var rawCount = 0;
    var smoothedSum = 0.0;
    var smoothedCount = 0;
    final rawRing = List<double>.filled(3, 0);
    final kRing = List<double>.filled(3, 0);
    for (var i = 0; i < candles.length; i++) {
      final high = candles[i].high;
      final low = candles[i].low;
      while (highIndices.isNotEmpty &&
          candles[highIndices.last].high <= high) {
        highIndices.removeLast();
      }
      highIndices.addLast(i);
      while (lowIndices.isNotEmpty &&
          candles[lowIndices.last].low >= low) {
        lowIndices.removeLast();
      }
      lowIndices.addLast(i);
      final oldest = i - period + 1;
      while (highIndices.isNotEmpty && highIndices.first < oldest) {
        highIndices.removeFirst();
      }
      while (lowIndices.isNotEmpty && lowIndices.first < oldest) {
        lowIndices.removeFirst();
      }
      if (i < period - 1) continue;
      final highest = candles[highIndices.first].high;
      final lowest = candles[lowIndices.first].low;
      final span = highest - lowest;
      if (span <= 0 || !span.isFinite) {
        rawCount = 0;
        rawSum = 0;
        smoothedCount = 0;
        smoothedSum = 0;
        continue;
      }
      final raw = 100 * (candles[i].close - lowest) / span;
      if (!raw.isFinite) continue;
      final rawSlot = rawCount % 3;
      if (rawCount >= 3) rawSum -= rawRing[rawSlot];
      rawRing[rawSlot] = raw;
      rawSum += raw;
      rawCount++;
      if (rawCount < 3) continue;
      final k = rawSum / 3;
      smoothK[i] = k;
      final kSlot = smoothedCount % 3;
      if (smoothedCount >= 3) smoothedSum -= kRing[kSlot];
      kRing[kSlot] = k;
      smoothedSum += k;
      smoothedCount++;
      if (smoothedCount >= 3) smoothD[i] = smoothedSum / 3;
    }
    return [
      ChartIndicatorPlot('%K', smoothK),
      ChartIndicatorPlot('%D', smoothD),
    ];
  }

  static List<double?> _atr(List<TradeCandle> candles, int period) {
    final values = List<double?>.filled(candles.length, null);
    if (candles.isEmpty) return values;
    var initial = 0.0;
    var last = 0.0;
    for (var i = 0; i < candles.length; i++) {
      final bar = candles[i];
      final trueRange = i == 0
          ? bar.high - bar.low
          : math.max(bar.high - bar.low,
              math.max((bar.high - candles[i - 1].close).abs(),
                  (bar.low - candles[i - 1].close).abs()));
      if (i < period) {
        initial += trueRange;
        if (i == period - 1) {
          last = initial / period;
          values[i] = last;
        }
      } else {
        last = (last * (period - 1) + trueRange) / period;
        values[i] = last;
      }
    }
    return values;
  }

  /// Display the same source-verified Supertrend (factor 3, ATR length).
  /// The raw V2 first-bar sentinel 0 is not a price overlay: hide it and
  /// all ATR warmup bars; leave gaps at each direction reversal.
  static List<ChartIndicatorPlot> _supertrend(List<TradeCandle> candles, int period) {
    final up = List<double?>.filled(candles.length, null);
    final down = List<double?>.filled(candles.length, null);
    final budget = PineRuntimeBudget();
    try {
      final state = PineSupertrendCandidate(budget, factor: 3, length: period);
      for (var i = 0; i < candles.length; i++) {
        final value = state.step(candles[i]);
        if (i < period - 1 || value.value == null) continue;
        if (value.direction == -1) {
          up[i] = value.value;
        } else {
          down[i] = value.value;
        }
      }
    } finally {
      budget.stop();
    }
    return [
      ChartIndicatorPlot('Up Trend', up, argbColor: 0xFF26A69A),
      ChartIndicatorPlot('Down Trend', down, argbColor: 0xFFEF5350),
    ];
  }

  /// DMI with Wilder smoothing; the selected length controls DI and ADX.
  /// Zero smoothed TR has no defined DI ratio. Keep it missing, and do
  /// not seed ADX with invented data. This edge policy is not TV-verified.
  static List<ChartIndicatorPlot> _dmi(List<TradeCandle> candles, int period) {
    final plus = List<double?>.filled(candles.length, null);
    final minus = List<double?>.filled(candles.length, null);
    final adx = List<double?>.filled(candles.length, null);
    final tr = _ChartWilder(period), p = _ChartWilder(period),
        m = _ChartWilder(period), a = _ChartWilder(period);
    for (var i = 1; i < candles.length; i++) {
      final bar = candles[i], previous = candles[i - 1];
      final up = bar.high - previous.high, down = previous.low - bar.low;
      final t = tr.step(math.max(bar.high - bar.low,
        math.max((bar.high - previous.close).abs(), (bar.low - previous.close).abs())));
      final gain = p.step(up > down && up > 0 ? up : 0.0);
      final loss = m.step(down > up && down > 0 ? down : 0.0);
      if (t == null || t <= 0 || gain == null || loss == null) continue;
      final diP = 100 * gain / t, diM = 100 * loss / t;
      plus[i] = diP;
      minus[i] = diM;
      final total = diP + diM;
      final smoothed = a.step(total == 0 ? 0.0 : (diP - diM).abs() / total);
      if (smoothed != null) adx[i] = 100 * smoothed;
    }
    return [
      ChartIndicatorPlot('+DI', plus, argbColor: 0xFF2962FF),
      ChartIndicatorPlot('-DI', minus, argbColor: 0xFFFF9800),
      ChartIndicatorPlot('ADX', adx, argbColor: 0xFFEF5350),
    ];
  }

  static ChartIndicatorOutput compute(
      List<TradeCandle> candles, ChartIndicatorDefinition indicator) {
    final length = indicator.period;
    if (length < 1 || length > 500 ||
        (indicator.kind == ChartIndicatorKind.rsi && length < 2) ||
        (indicator.kind == ChartIndicatorKind.macd &&
          !ChartIndicatorLibraryState.validMacdLengths(length,
            indicator.macdSlow, indicator.macdSignal))) {
      return ChartIndicatorOutput(indicator, const []);
    }
    // Replay CandlePrefix clamps all reads to already-revealed bars.
    final close = List<double>.generate(
        candles.length, (i) => candles[i].close, growable: false);
    final plots = switch (indicator.kind) {
      ChartIndicatorKind.sma =>
        [ChartIndicatorPlot('SMA', _sma(close, length))],
      ChartIndicatorKind.ema =>
        [ChartIndicatorPlot('EMA', ema(close, length))],
      ChartIndicatorKind.bollinger => _bollinger(close, length),
      ChartIndicatorKind.rsi =>
        [ChartIndicatorPlot('RSI', _rsi(close, length))],
      ChartIndicatorKind.macd => _macd(close, length,
          indicator.macdSlow, indicator.macdSignal),
      ChartIndicatorKind.atr =>
        [ChartIndicatorPlot('ATR', _atr(candles, length))],
      ChartIndicatorKind.stochastic => _stochastic(candles, length),
      ChartIndicatorKind.roc =>
        [ChartIndicatorPlot('ROC', _roc(close, length))],
      ChartIndicatorKind.supertrend => _supertrend(candles, length),
      ChartIndicatorKind.dmi => _dmi(candles, length),
      ChartIndicatorKind.pine => [
        for (final plot in _evaluatePineLanguage(
            indicator.pineSource!, candles))
          ChartIndicatorPlot(plot.title, plot.values,
              histogram: plot.histogram,
              argbColor: plot.argbColor, width: plot.width),
      ],
    };
    return ChartIndicatorOutput(indicator, plots);
  }
  /// Original executable numeric programs always retain their original
  /// compiler/runtime; only new syntax enters the bounded Stage 3a engine.
  static List<PineSubsetPlot> _evaluatePineLanguage(
      String source,List<TradeCandle> candles) {
    final old=PineSubsetProgram.tryCompile(source);
    if(old!=null) return old.evaluateIncrementally(candles);
    return PineV6LanguageProgram.compile(source).evaluate(
        candles,maxLoopIterations:2000);
  }

}

typedef _Moments = ({int count, double mean, double m2});
typedef _MomentEntry = ({double value, _Moments aggregate});

/// Pairwise centered moments avoid subtracting nearly equal large squares.
/// A two-stack FIFO needs O(period) memory and amortized O(1) work per bar.
/// Each window only contains current/past source values; old extremes do
/// not contaminate subsequent tight price ranges.
class _RollingMoments {
  _RollingMoments(this.capacity);
  final int capacity;
  final _incoming = <_MomentEntry>[];
  final _outgoing = <_MomentEntry>[];
  static const _Moments _empty = (count: 0, mean: 0.0, m2: 0.0);

  static _Moments _combine(_Moments a, _Moments b) {
    if (a.count == 0) return b;
    if (b.count == 0) return a;
    final count = a.count + b.count;
    final delta = b.mean - a.mean;
    return (count: count,
      mean: a.mean + delta * (b.count / count),
      m2: a.m2 + b.m2 + delta * delta * a.count * b.count / count);
  }

  static void _push(List<_MomentEntry> stack, double value) {
    final previous = stack.isEmpty ? _empty : stack.last.aggregate;
    stack.add((value: value, aggregate: _combine(previous,
      (count: 1, mean: value, m2: 0.0))));
  }

  void add(double value) {
    _push(_incoming, value);
    if (_incoming.length + _outgoing.length > capacity) {
      if (_outgoing.isEmpty) {
        while (_incoming.isNotEmpty) {
          _push(_outgoing, _incoming.removeLast().value);
        }
      }
      _outgoing.removeLast();
    }
  }

  _Moments get moments => _combine(
    _outgoing.isEmpty ? _empty : _outgoing.last.aggregate,
    _incoming.isEmpty ? _empty : _incoming.last.aggregate);
}

/// Constant-size causal Wilder accumulator, independent of broker execution.
class _ChartWilder {
  _ChartWilder(this.length);
  final int length;
  int _count = 0;
  double _sum = 0;
  double? _value;
  double? step(double sample) {
    final last = _value;
    if (last == null) {
      _sum += sample;
      if (++_count == length) _value = _sum / length;
    } else {
      _value = (sample + (length - 1) * last) / length;
    }
    return _value;
  }
}
