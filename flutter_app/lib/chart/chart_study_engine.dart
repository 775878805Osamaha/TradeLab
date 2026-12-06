import 'dart:math' as math;

import '../data/tradelab_data.dart';
import 'chart_rolling_extrema.dart';
import 'chart_value_prefix.dart';

enum ChartStudy { rsi, atr, macd, dmi, stochastic, roc, cci, williamsR, momentum, awesomeOscillator, choppiness }

typedef ChartStudyParameters = ({int length, int slow, int signal});

extension ChartStudyTitle on ChartStudy {
  ChartStudyParameters get defaults => switch (this) {
    ChartStudy.macd => (length: 12, slow: 26, signal: 9),
    ChartStudy.dmi => (length: 14, slow: 0, signal: 14),
    ChartStudy.stochastic => (length: 14, slow: 3, signal: 3),
    ChartStudy.roc => (length: 9, slow: 0, signal: 0),
    ChartStudy.cci => (length: 20, slow: 0, signal: 0),
    ChartStudy.momentum => (length: 10, slow: 0, signal: 0),
    ChartStudy.awesomeOscillator => (length: 5, slow: 34, signal: 0),
    _ => (length: 14, slow: 0, signal: 0),
  };

  String get title => titleFor(defaults);

  String titleFor(ChartStudyParameters p) => switch (this) {
    ChartStudy.rsi => 'RSI ${p.length}',
    ChartStudy.atr => 'ATR ${p.length}',
    ChartStudy.macd => 'MACD ${p.length}/${p.slow}/${p.signal}',
    ChartStudy.dmi => p.length == p.signal
      ? 'DMI / ADX ${p.length}' : 'DMI / ADX ${p.length}/${p.signal}',
    ChartStudy.stochastic => 'Stochastic ${p.length}/${p.slow}/${p.signal}',
    ChartStudy.roc => 'ROC ${p.length}',
    ChartStudy.cci => 'CCI ${p.length}',
    ChartStudy.williamsR => 'Williams %R ${p.length}',
    ChartStudy.momentum => 'Momentum ${p.length}',
    ChartStudy.awesomeOscillator => 'AO ${p.length}/${p.slow}',
    ChartStudy.choppiness => 'CHOP ${p.length}',
  };

  bool accepts(ChartStudyParameters p) {
    bool bounded(int n) => n >= 1 && n <= 500;
    if (!bounded(p.length)) return false;
    return switch (this) {
      ChartStudy.rsi => p.length >= 2,
      ChartStudy.atr => true,
      ChartStudy.macd => bounded(p.slow) && bounded(p.signal) &&
        p.length < p.slow,
      ChartStudy.dmi => bounded(p.signal),
      ChartStudy.stochastic => bounded(p.slow) && bounded(p.signal),
      ChartStudy.roc => true,
      ChartStudy.cci || ChartStudy.choppiness => p.length >= 2,
      ChartStudy.williamsR || ChartStudy.momentum => true,
      ChartStudy.awesomeOscillator => bounded(p.slow) && p.length < p.slow,
    };
  }
}

class ChartStudyLine {
  ChartStudyLine(this.name, List<double?> values, this.argb, {
    this.histogram = false,
  }) : values = List<double?>.unmodifiable(values);

  ChartStudyLine.appendView(ChartStudyLine template,List<double?> buffer,int count)
      :name=template.name,argb=template.argb,histogram=template.histogram,
       values=ChartValuePrefix(buffer,count);
  ChartStudyLine._prefix(ChartStudyLine source, int count)
      : name = source.name, argb = source.argb, histogram = source.histogram,
        values = ChartValuePrefix(source.values, count);
  ChartStudyLine prefix(int count) => ChartStudyLine._prefix(this, count);

  final String name;
  final List<double?> values;
  final int argb;
  final bool histogram;
}

/// Native causal chart calculations ported from the advanced chart engine.
/// Only reads the supplied confirmed candle list, including Replay prefixes.
class ChartStudyEngine {
  const ChartStudyEngine._();

  static List<ChartStudyLine> calculate(
      List<TradeCandle> candles, ChartStudy study,
      {ChartStudyParameters? parameters}) {
    final p = parameters ?? study.defaults;
    if (!study.accepts(p)) {
      throw ArgumentError.value(p, 'parameters', 'Invalid study lengths');
    }
    final close = candles.map((bar) => bar.close).toList(growable: false);
    return List<ChartStudyLine>.unmodifiable(switch (study) {
      ChartStudy.rsi => [ChartStudyLine('RSI', _rsi(close, p.length), 0xFF7E57C2)],
      ChartStudy.atr => [ChartStudyLine('ATR', _atr(candles, p.length), 0xFFB71C1C)],
      ChartStudy.macd => _macd(close, p),
      ChartStudy.dmi => _dmi(candles, p.length, p.signal),
      ChartStudy.stochastic => _stochastic(candles, p),
      ChartStudy.roc => [ChartStudyLine('ROC', _roc(close, p.length), 0xFF2962FF)],
      ChartStudy.cci => [ChartStudyLine('CCI', _cci(candles, p.length), 0xFF7E57C2)],
      ChartStudy.williamsR => [ChartStudyLine('%R', _rangeOscillator(candles, p.length, williams: true), 0xFF7E57C2)],
      ChartStudy.momentum => [ChartStudyLine('MOM', _momentum(close, p.length), 0xFF2962FF)],
      ChartStudy.awesomeOscillator => [ChartStudyLine('AO', _awesome(candles, p.length, p.slow), 0xFF26A69A, histogram: true)],
      ChartStudy.choppiness => [ChartStudyLine('CHOP', _choppiness(candles, p.length), 0xFF2962FF)],
    });
  }

  static List<double?> _smooth(List<double?> source, int length) {
    final out = List<double?>.filled(source.length, null);
    var sum = 0.0;
    var count = 0;
    for (var i = 0; i < source.length; i++) {
      final value = source[i];
      if (value != null && value.isFinite) { sum += value; count++; }
      if (i >= length) {
        final old = source[i - length];
        if (old != null && old.isFinite) { sum -= old; count--; }
      }
      if (count == length) out[i] = sum / length;
    }
    return out;
  }

  static List<ChartStudyLine> _stochastic(
      List<TradeCandle> candles, ChartStudyParameters p) {
    final raw = _rangeOscillator(candles, p.length);
    final k = _smooth(raw, p.slow);
    final d = _smooth(k, p.signal);
    return [ChartStudyLine('%K', k, 0xFF2962FF),
      ChartStudyLine('%D', d, 0xFFFF9800)];
  }

  static List<double?> _rangeOscillator(List<TradeCandle> candles, int length,
      {bool williams = false}) {
    final window = ChartRollingExtrema(length);
    final out = List<double?>.filled(candles.length, null);
    for (var i = 0; i < candles.length; i++) {
      final c = candles[i];
      final range = window.add(c.high, c.low);
      if (range == null || range.high <= range.low || !c.close.isFinite) continue;
      out[i] = williams ? -100 * (range.high - c.close) / (range.high - range.low)
          : 100 * (c.close - range.low) / (range.high - range.low);
    }
    return out;
  }

  static List<double?> _momentum(List<double> close, int length) {
    final out = List<double?>.filled(close.length, null);
    for (var i = length; i < close.length; i++) {
      final change = close[i] - close[i - length];
      if (change.isFinite) out[i] = change;
    }
    return out;
  }

  static List<double?> _awesome(List<TradeCandle> candles, int fast, int slow) {
    final median = candles.map<double?>((b) => (b.high + b.low) / 2).toList();
    final a = _smooth(median, fast), b = _smooth(median, slow);
    return List<double?>.generate(candles.length, (i) =>
      a[i] == null || b[i] == null ? null : a[i]! - b[i]!);
  }

  static List<double?> _choppiness(List<TradeCandle> candles, int length) {
    final out = List<double?>.filled(candles.length, null);
    final window = ChartRollingExtrema(length);
    final tr = List<double?>.filled(length, null);
    var total = 0.0, valid = 0;
    for (var i = 0; i < candles.length; i++) {
      final c = candles[i];
      final range = window.add(c.high, c.low);
      final previous = i == 0 ? c.close : candles[i - 1].close;
      final value = i == 0 ? c.high - c.low : math.max(c.high - c.low,
          math.max((c.high - previous).abs(), (c.low - previous).abs()));
      final slot=i%length, old=tr[slot];
      final sample=value.isFinite && value>=0 && c.high>=c.low?value:null;
      if(sample!=null){total+=sample;valid++;}
      if(i>=length&&old!=null){total-=old;valid--;}
      tr[slot]=sample;
      if (range == null || valid != length || range.high <= range.low || total <= 0) continue;
      final ratio = total / (range.high - range.low);
      if (ratio.isFinite && ratio > 0) out[i] = 100 * math.log(ratio) / math.log(length);
    }
    return out;
  }

  static List<double?> _roc(List<double> close, int length) {
    final out = List<double?>.filled(close.length, null);
    for (var i = length; i < close.length; i++) {
      final base = close[i - length];
      if (base.isFinite && base != 0 && close[i].isFinite) {
        out[i] = 100 * (close[i] - base) / base;
      }
    }
    return out;
  }

  static List<double?> _cci(List<TradeCandle> candles, int length) {
    final typical = candles.map((b) => (b.high + b.low + b.close) / 3).toList();
    final out = List<double?>.filled(candles.length, null);
    for (var i = length - 1; i < typical.length; i++) {
      var sum = 0.0;
      final first = i - length + 1;
      for (var j = first; j <= i; j++) { sum += typical[j]; }
      final mean = sum / length;
      var deviation = 0.0;
      for (var j = first; j <= i; j++) {
        deviation += (typical[j] - mean).abs();
      }
      deviation /= length;
      if (deviation.isFinite && deviation > 0 && mean.isFinite) {
        out[i] = (typical[i] - mean) / (.015 * deviation);
      }
    }
    return out;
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


  static List<ChartStudyLine> _macd(List<double> close, ChartStudyParameters p) {
    final fast = _macdSeededEma(close, p.length);
    final slow = _macdSeededEma(close, p.slow);
    final line = List<double?>.generate(close.length, (i) =>
      fast[i] == null || slow[i] == null ? null : fast[i]! - slow[i]!);
    final signal = _macdSeededEma(line, p.signal);
    final histogram = List<double?>.generate(close.length, (i) =>
      line[i] == null || signal[i] == null ? null : line[i]! - signal[i]!);
    return [
      ChartStudyLine('MACD', line, 0xFF2962FF),
      ChartStudyLine('Signal', signal, 0xFFFF9800),
      ChartStudyLine('Histogram', histogram, 0xFF26A69A, histogram: true),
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

  static List<ChartStudyLine> _dmi(List<TradeCandle> candles, int period, int smoothing) {
    final plus = List<double?>.filled(candles.length, null);
    final minus = List<double?>.filled(candles.length, null);
    final adx = List<double?>.filled(candles.length, null);
    final tr = _ChartWilder(period), p = _ChartWilder(period),
        m = _ChartWilder(period), a = _ChartWilder(smoothing);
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
      ChartStudyLine('+DI', plus, 0xFF2962FF),
      ChartStudyLine('-DI', minus, 0xFFFF9800),
      ChartStudyLine('ADX', adx, 0xFFEF5350),
    ];
  }


}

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

/// One-source bounded cache; panning changes only the viewport, not data.
/// ChartScreen supplies immutable-by-convention snapshots or read-only prefixes.
class ChartStudyCache {
  List<TradeCandle>? _source;
  final Map<ChartStudy, (ChartStudyParameters, List<ChartStudyLine>)> _values = {};

  List<ChartStudyLine> valuesFor(List<TradeCandle> candles, ChartStudy study,
      {ChartStudyParameters? parameters}) {
    if (!identical(candles, _source)) {
      _source = candles;
      _values.clear();
    }
    final p = parameters ?? study.defaults;
    final cached = _values[study];
    if (cached != null && cached.$1 == p) return cached.$2;
    final lines = ChartStudyEngine.calculate(candles, study, parameters: p);
    _values[study] = (p, lines);
    return lines;
  }
}
