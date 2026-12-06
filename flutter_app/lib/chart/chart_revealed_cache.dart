import '../data/tradelab_data.dart';
import 'chart_value_prefix.dart';

/// Reuse causal indicator results on rewind and repeated frames. The engine
/// only receives candles already revealed to the caller, never an unrevealed
/// suffix. The source identity is used solely to invalidate cached history.
class ChartRevealedCache<T> {
  Object? _source, _parameters;
  int _calculated = -1, _published = -1;
  T? _result, _view;

  T valuesFor(List<TradeCandle> revealed, Object sourceIdentity, Object parameters,
      T Function(List<TradeCandle>) calculate, T Function(T, int) prefix) {
    if (!identical(_source, sourceIdentity) || _parameters != parameters ||
        revealed.length > _calculated) {
      // Publish source and parameters only after a successful calculation.
      final next = calculate(revealed);
      _source = sourceIdentity;
      _parameters = parameters;
      _result = next;
      _calculated = revealed.length;
      _published = -1;
    }
    if (_published != revealed.length) {
      _view = revealed.length == _calculated
        ? _result! : prefix(_result!, revealed.length);
      _published = revealed.length;
    }
    return _view!;
  }
}

/// O(newly revealed bars) moving-average evaluation, with O(1) rewind views.
/// The rolling sum and EMA recurrence match their standalone implementations.
class ChartReplayMovingAverage {
  ChartReplayMovingAverage({required this.exponential});
  final bool exponential;
  Object? _source;
  int _period = 0, _processed = 0, _missing = 0, _published = -1;
  double _sum = 0;
  double? _ema;
  List<double?> _values = [];
  List<double?>? _view;

  List<double?> valuesFor(List<TradeCandle> revealed, Object source, int length) {
    if (!identical(_source, source) || _period != length) {
      _source = source; _period = length; _processed = 0;
      _missing = 0; _sum = 0; _ema = null; _values = [];
      _published = -1;
    }
    if (length < 1 || length > 500) {
      if (_published != revealed.length) {
        _view = List.unmodifiable(List<double?>.filled(revealed.length, null));
        _published = revealed.length;
      }
      return _view!;
    }
    final alpha = 2.0 / (length + 1);
    for (var i = _processed; i < revealed.length; i++) {
      final close = revealed[i].close;
      double? value;
      if (exponential) {
        if (close.isFinite) {
          _ema = _ema == null ? close : alpha * close + (1 - alpha) * _ema!;
          value = _ema;
        }
      } else {
        if (close.isFinite) { _sum += close; } else { _missing++; }
        if (i >= length) {
          final old = revealed[i - length].close;
          if (old.isFinite) { _sum -= old; } else { _missing--; }
        }
        if (i >= length - 1 && _missing == 0 && _sum.isFinite) {
          value = _sum / length;
        }
      }
      _values.add(value);
      _processed++;
    }
    if (_published != revealed.length) {
      _view = ChartValuePrefix(_values, revealed.length);
      _published = revealed.length;
    }
    return _view!;
  }
}
