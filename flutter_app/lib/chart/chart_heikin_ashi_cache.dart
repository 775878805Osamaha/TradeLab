import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'candle_prefix.dart';

/// Append-only price transform. Only the caller's verified append path
/// may retain a generation token. Replacing or prepending history requires
/// a new token, because every subsequent HA open can change.
class ChartHeikinAshiCache {
  Object? _generation;
  List<TradeCandle> _bars=[];
  CandlePrefix? _view;
  int get processedBars=>_bars.length;
  List<TradeCandle> valuesFor(List<TradeCandle> raw,Object generation){
    if(!identical(generation,_generation)||raw.length<_bars.length){
      _generation=generation;
      _bars=[];
      _view=null;
    }
    for(var i=_bars.length;i<raw.length;i++){
      final bar=raw[i];
      final close=(bar.open+bar.high+bar.low+bar.close)/4;
      final open=i==0?(bar.open+bar.close)/2:(_bars.last.open+_bars.last.close)/2;
      _bars.add(TradeCandle(open,math.max(bar.high,math.max(open,close)),
        math.min(bar.low,math.min(open,close)),close));
    }
    if(_view==null||_view!.length!=raw.length)_view=CandlePrefix(_bars,raw.length);
    return _view!;
  }
}
