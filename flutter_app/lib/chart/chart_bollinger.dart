import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'chart_value_prefix.dart';

/// Population standard deviation (Pine ta.stdev's default biased mode).
/// All values derive from the supplied source prefix only.
class ChartBollingerValues {
  ChartBollingerValues(List<double?> basis, List<double?> upper, List<double?> lower)
    : basis = List.unmodifiable(basis), upper = List.unmodifiable(upper),
      lower = List.unmodifiable(lower);
  ChartBollingerValues._appendView(List<double?> a,List<double?> b,List<double?> c,int count)
    : basis=ChartValuePrefix(a,count),upper=ChartValuePrefix(b,count),lower=ChartValuePrefix(c,count);
  ChartBollingerValues._prefix(ChartBollingerValues source, int count)
    : basis = ChartValuePrefix(source.basis, count),
      upper = ChartValuePrefix(source.upper, count),
      lower = ChartValuePrefix(source.lower, count);
  ChartBollingerValues prefix(int count) => ChartBollingerValues._prefix(this, count);
  final List<double?> basis, upper, lower;
  List<List<double?>> get lines => [basis, upper, lower];
}

abstract final class ChartBollinger {
  static ChartBollingerValues calculate(List<TradeCandle> candles,
      {int length = 20, double factor = 2}) {
    if (length < 2 || length > 500 || !factor.isFinite ||
        factor <= 0 || factor > 100) throw ArgumentError('Invalid Bollinger inputs');
    final basis = List<double?>.filled(candles.length, null);
    final upper = List<double?>.filled(candles.length, null);
    final lower = List<double?>.filled(candles.length, null);
    // A two-stack aggregate queue maintains numerically stable population
    // variance in amortized O(1) per bar and O(length) working memory.
    final window = _BandMoments(length);
    var missing = 0;
    for (var i = 0; i < candles.length; i++) {
      final value = candles[i].close;
      if (!value.isFinite) missing++;
      if (i >= length && !candles[i - length].close.isFinite) missing--;
      window.add(value.isFinite ? value : 0);
      if (i < length - 1 || missing > 0) continue;
      final moments = window.moments;
      final middle = moments.mean;
      final sd = factor * math.sqrt(math.max(0.0, moments.m2 / moments.count));
      if (!middle.isFinite || !sd.isFinite) continue;
      basis[i] = middle;
      upper[i] = middle + sd;
      lower[i] = middle - sd;
    }
    return ChartBollingerValues(basis, upper, lower);
  }
}

class ChartBollingerCache {
  List<TradeCandle>? _source;
  int? _length;
  double? _factor;
  ChartBollingerValues? _values;

  ChartBollingerValues valuesFor(List<TradeCandle> candles, int length, double factor) {
    if (!identical(candles, _source) || _length != length || _factor != factor) {
      final result = ChartBollinger.calculate(candles, length: length, factor: factor);
      _source = candles;
      _length = length;
      _factor = factor;
      _values = result;
    }
    return _values!;
  }
}

typedef _Moments = ({int count, double mean, double m2});
typedef _MomentEntry = ({double value, _Moments aggregate});

class _BandMoments {
  _BandMoments(this.capacity);
  final int capacity;
  final _incoming = <_MomentEntry>[], _outgoing = <_MomentEntry>[];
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
    final prev = stack.isEmpty ? _empty : stack.last.aggregate;
    stack.add((value: value, aggregate: _combine(prev,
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

/// Incremental causal overlay. All published views retain their original
/// length; resetting source/inputs allocates new buffers rather than mutating
/// the old snapshots held by painters or inspection windows.
class ChartReplayBollinger {
  Object? _source;
  int _length=0,_processed=0,_published=-1,_missing=0;
  double _factor=0;
  _BandMoments? _window;
  List<double?> _basis=[],_upper=[],_lower=[];
  ChartBollingerValues? _view;
  int get processedBars=>_processed;
  ChartBollingerValues valuesFor(List<TradeCandle> candles,Object source,
      int length,double factor){
    if(length<2||length>500||!factor.isFinite||factor<=0||factor>100){
      throw ArgumentError('Invalid Bollinger inputs');
    }
    if(!identical(_source,source)||_length!=length||_factor!=factor){
      _source=source;_length=length;_factor=factor;
      _processed=0;_published=-1;_missing=0;_window=_BandMoments(length);
      _basis=[];_upper=[];_lower=[];
    }
    final window=_window!;
    for(var i=_processed;i<candles.length;i++){
      final value=candles[i].close;
      if(!value.isFinite)_missing++;
      if(i>=length&&!candles[i-length].close.isFinite)_missing--;
      window.add(value.isFinite?value:0);
      double? basis,upper,lower;
      if(i>=length-1&&_missing==0){
        final m=window.moments;
        final middle=m.mean;
        final sd=factor*math.sqrt(math.max(0.0,m.m2/m.count));
        if(middle.isFinite&&sd.isFinite){
          basis=middle;upper=middle+sd;lower=middle-sd;
        }
      }
      _basis.add(basis);_upper.add(upper);_lower.add(lower);_processed++;
    }
    if(_published!=candles.length){
      _view=ChartBollingerValues._appendView(_basis,_upper,_lower,candles.length);
      _published=candles.length;
    }
    return _view!;
  }
}
