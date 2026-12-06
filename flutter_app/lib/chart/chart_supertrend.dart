import 'dart:math' as math;

import '../data/tradelab_data.dart';
import 'chart_value_prefix.dart';

class ChartSupertrendValues {
  ChartSupertrendValues(List<double?> up, List<double?> down)
      : up = List<double?>.unmodifiable(up),
        down = List<double?>.unmodifiable(down);

  ChartSupertrendValues._appendView(List<double?> a,List<double?> b,int count)
      : up=ChartValuePrefix(a,count),down=ChartValuePrefix(b,count);
  ChartSupertrendValues._prefix(ChartSupertrendValues source, int count)
      : up = ChartValuePrefix(source.up, count),
        down = ChartValuePrefix(source.down, count);
  ChartSupertrendValues prefix(int count) => ChartSupertrendValues._prefix(this, count);

  final List<double?> up;
  final List<double?> down;
}

/// Native Supertrend, factor 3 / ATR 10, using the same band recurrence
/// as the V2-reference-tested advanced branch. The warmup sentinel is not
/// a price; the two trend segments deliberately break at reversals.
class ChartSupertrend {
  const ChartSupertrend._();

  static ChartSupertrendValues calculate(List<TradeCandle> candles,
      {int length = 10, double factor = 3.0}) {
    if (length < 1 || length > 500 || !factor.isFinite ||
        factor <= 0 || factor > 100) {
      throw ArgumentError('Invalid Supertrend settings');
    }
    final up = List<double?>.filled(candles.length, null);
    final down = List<double?>.filled(candles.length, null);
    var samples = 0;
    var trSum = 0.0;
    double? atr, previousClose, upperBand, lowerBand, trend;
    for (var i = 0; i < candles.length; i++) {
      final bar = candles[i];
      final prevClose = previousClose;
      final previousAtr = atr;
      final tr = prevClose == null ? bar.high - bar.low :
        math.max(bar.high - bar.low, math.max(
          (bar.high - prevClose).abs(), (bar.low - prevClose).abs()));
      if (atr == null) {
        trSum += tr;
        samples++;
        if (samples == length) atr = trSum / length;
      } else {
        atr = (tr + (length - 1) * atr) / length;
      }
      final mid = (bar.high + bar.low) / 2;
      final upper = atr == null ? null : mid + factor * atr;
      final lower = atr == null ? null : mid - factor * atr;
      final prevUpper = upperBand ?? 0.0;
      final prevLower = lowerBand ?? 0.0;
      upperBand = ((upper != null && upper < prevUpper) ||
          (prevClose != null && prevClose > prevUpper)) ? upper : prevUpper;
      lowerBand = ((lower != null && lower > prevLower) ||
          (prevClose != null && prevClose < prevLower)) ? lower : prevLower;
      final int direction;
      if (previousAtr == null) {
        direction = 1;
      } else if (trend != null && trend == prevUpper) {
        direction = upperBand != null && bar.close > upperBand ? -1 : 1;
      } else {
        direction = lowerBand != null && bar.close < lowerBand ? 1 : -1;
      }
      trend = direction == -1 ? lowerBand : upperBand;
      previousClose = bar.close;
      if (i < length - 1 || trend == null) continue;
      if (direction == -1) {
        up[i] = trend;
      } else {
        down[i] = trend;
      }
    }
    return ChartSupertrendValues(up, down);
  }
}

/// Cache one source identity. Replay passes a stable, read-only prefix.
class ChartSupertrendCache {
  List<TradeCandle>? _source;
  ChartSupertrendValues? _result;
  int? _length;
  double? _factor;

  ChartSupertrendValues valuesFor(List<TradeCandle> candles,
      {int length = 10, double factor = 3.0}) {
    if (!identical(candles, _source) || _length != length || _factor != factor) {
      final result = ChartSupertrend.calculate(candles, length: length, factor: factor);
      _source = candles;
      _length = length;
      _factor = factor;
      _result = result;
    }
    return _result!;
  }
}

/// Stateful exact recurrence for advancing a revealed prefix one bar at a time.
class ChartReplaySupertrend {
  Object? _source;
  int _length=0,_processed=0,_published=-1,_samples=0;
  double _factor=0,_trSum=0;
  double? _atr,_previousClose,_upperBand,_lowerBand,_trend;
  List<double?> _up=[],_down=[];
  ChartSupertrendValues? _view;
  int get processedBars=>_processed;
  ChartSupertrendValues valuesFor(List<TradeCandle> candles,Object source,
      int length,double factor){
    if(length<1||length>500||!factor.isFinite||factor<=0||factor>100){
      throw ArgumentError('Invalid Supertrend settings');
    }
    if(!identical(_source,source)||_length!=length||_factor!=factor){
      _source=source;_length=length;_factor=factor;
      _processed=0;_published=-1;_samples=0;_trSum=0;
      _atr=null;_previousClose=null;_upperBand=null;_lowerBand=null;_trend=null;
      _up=[];_down=[];
    }
    for(var i=_processed;i<candles.length;i++){
      final bar=candles[i],prevClose=_previousClose,previousAtr=_atr;
      final tr=prevClose==null?bar.high-bar.low:
        math.max(bar.high-bar.low,math.max((bar.high-prevClose).abs(),(bar.low-prevClose).abs()));
      final atr=_atr;
      if(atr==null){
        _trSum+=tr;_samples++;
        if(_samples==length)_atr=_trSum/length;
      }else{
        _atr=(tr+(length-1)*atr)/length;
      }
      final mid=(bar.high+bar.low)/2;
      final currentAtr=_atr;
      final upper=currentAtr==null?null:mid+factor*currentAtr;
      final lower=currentAtr==null?null:mid-factor*currentAtr;
      final prevUpper=_upperBand??0.0,prevLower=_lowerBand??0.0;
      _upperBand=((upper!=null&&upper<prevUpper)||(prevClose!=null&&prevClose>prevUpper))?upper:prevUpper;
      _lowerBand=((lower!=null&&lower>prevLower)||(prevClose!=null&&prevClose<prevLower))?lower:prevLower;
      final int direction;
      if(previousAtr==null){direction=1;}
      else if(_trend!=null&&_trend==prevUpper){
        direction=_upperBand!=null&&bar.close>_upperBand!?-1:1;
      }else{
        direction=_lowerBand!=null&&bar.close<_lowerBand!?1:-1;
      }
      _trend=direction==-1?_lowerBand:_upperBand;
      _previousClose=bar.close;
      final ready=i>=length-1&&_trend!=null;
      _up.add(ready&&direction==-1?_trend:null);
      _down.add(ready&&direction==1?_trend:null);
      _processed++;
    }
    if(_published!=candles.length){
      _view=ChartSupertrendValues._appendView(_up,_down,candles.length);
      _published=candles.length;
    }
    return _view!;
  }
}
