import 'dart:math' as math;
import '../data/tradelab_data.dart';

/// An immutable inspection window over only the currently revealed candles.
class ChartDataWindow {
  ChartDataWindow({required List<TradeCandle> candles,required List<int> timestamps,
    required Map<String,List<double?>> series,required this.symbol,required this.source,
    required this.timeframe,required this.replay,required int selected})
    : candles=List.unmodifiable(candles),
      timestamps=List.unmodifiable(timestamps.take(candles.length)),
      series=Map.unmodifiable({for(final e in series.entries)
        e.key:List<double?>.unmodifiable(e.value.take(candles.length))}),
      initial=selected.clamp(0,math.max(0,candles.length-1)).toInt();
  final List<TradeCandle> candles;
  final List<int> timestamps;
  final Map<String,List<double?>> series;
  final String symbol,source,timeframe;
  final bool replay;
  final int initial;
  int get count=>candles.length;
  String? timestampAt(int index){
    if(index<0||index>=count||index>=timestamps.length||timestamps[index]<=0)return null;
    return DateTime.fromMillisecondsSinceEpoch(timestamps[index],isUtc:true).toIso8601String();
  }
  static String format(double? value)=>value==null||!value.isFinite?'—':value.toString();
  Map<String,double?> valuesAt(int index){
    RangeError.checkValidIndex(index,candles);
    final c=candles[index];
    final previous=index>0?candles[index-1].close:null;
    final change=previous!=null&&previous.isFinite?c.close-previous:null;
    return {
      'Open':c.open,'High':c.high,'Low':c.low,'Close':c.close,
      'Change':change,'Change %':change!=null&&previous!=0?change/previous!*100:null,
      for(final e in series.entries)e.key:index<e.value.length?e.value[index]:null,
    };
  }
  String copyAt(int index)=>[
    'Symbol\t$symbol','Source\t$source','Interval\t$timeframe',
    'UTC\t${timestampAt(index)??"—"}','Replay\t$replay',
    for(final e in valuesAt(index).entries)'${e.key}\t${format(e.value)}',
  ].join('\n');
}
