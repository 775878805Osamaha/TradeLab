import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'candle_prefix.dart';

/// The two chart surfaces use identical OHLC arithmetic. Keep the regular
/// sum/division fast path and its historical rounding. If intermediate
/// addition overflows on finite inputs, divide before summing to recover the
/// bounded mean; this does not change raw execution prices.
TradeCandle projectHeikinAshiBar(TradeCandle raw, TradeCandle? previous) {
  final left = previous?.open ?? raw.open;
  final right = previous?.close ?? raw.close;
  final opens = left + right;
  final closes = raw.open + raw.high + raw.low + raw.close;
  final open = opens.isFinite ? opens / 2 : left / 2 + right / 2;
  final close = closes.isFinite ? closes / 4 :
      (raw.open / 4 + raw.high / 4) + (raw.low / 4 + raw.close / 4);
  return TradeCandle(open, math.max(raw.high, math.max(open, close)),
      math.min(raw.low, math.min(open, close)), close);
}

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
      _bars.add(projectHeikinAshiBar(raw[i], i == 0 ? null : _bars.last));
    }
    if(_view==null||_view!.length!=raw.length)_view=CandlePrefix(_bars,raw.length);
    return _view!;
  }
}
