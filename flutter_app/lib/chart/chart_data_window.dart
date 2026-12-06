import 'dart:math' as math;
import '../data/tradelab_data.dart';

/// An immutable inspection window over only the currently revealed candles.
class ChartDataWindow {
  ChartDataWindow({required List<TradeCandle> candles,required List<int> timestamps,
    required Map<String,List<double?>> series,required this.symbol,required this.source,
    required this.timeframe,required this.replay,required int selected,
    this.priceKind='OHLC', List<TradeCandle>? sourceCandles})
    : candles=List.unmodifiable(candles),
      sourceCandles=sourceCandles==null?null:List<TradeCandle>.unmodifiable(sourceCandles.take(candles.length)),
      timestamps=List.unmodifiable(timestamps.take(candles.length)),
      series=Map.unmodifiable({for(final e in series.entries)
        e.key:List<double?>.unmodifiable(e.value.take(candles.length))}),
      initial=selected.clamp(0,math.max(0,candles.length-1)).toInt();
  final List<TradeCandle> candles;
  final List<TradeCandle>? sourceCandles;
  static const sourceColumns=['Source Open','Source High','Source Low','Source Close'];
  bool get hasSourcePrices=>sourceCandles!=null && sourceCandles!.length==count;
  final List<int> timestamps;
  final Map<String,List<double?>> series;
  final String symbol,source,timeframe,priceKind;
  static const maxExportRows=5000;
  static const baseColumns=['Open','High','Low','Close','Change','Change %'];
  final bool replay;
  final int initial;
  int get count=>candles.length;
  String? timestampAt(int index){
    if(index<0||index>=count||index>=timestamps.length||timestamps[index]<=0)return null;
    return DateTime.fromMillisecondsSinceEpoch(timestamps[index],isUtc:true).toIso8601String();
  }
  static String format(double? value)=>value==null||!value.isFinite?'—':value.toString();

  /// Exact, one-based bar selection; never silently clamp user-entered input.
  int? indexFromNumber(String input){
    final n=int.tryParse(input.trim());
    return n!=null&&n>=1&&n<=count?n-1:null;
  }

  /// UTC timestamp search returns all matching revealed rows, including
  /// duplicate Range timestamps. No future or nearest-bar substitution.
  List<int> indicesAtUtc(String input){
    final stamp=input.trim();
    if(!RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?Z
  Map<String,double?> valuesAt(int index){
    RangeError.checkValidIndex(index,candles);
    final c=candles[index];
    final previous=index>0?candles[index-1].close:null;
    final change=previous!=null&&previous.isFinite?c.close-previous:null;
    return {
      'Open':c.open,'High':c.high,'Low':c.low,'Close':c.close,
      'Change':change,'Change %':change!=null&&previous!=0?change/previous!*100:null,
      if(hasSourcePrices)...{
        'Source Open':sourceCandles![index].open,
        'Source High':sourceCandles![index].high,
        'Source Low':sourceCandles![index].low,
        'Source Close':sourceCandles![index].close,
      },
      for(final e in series.entries)
        if(!baseColumns.contains(e.key)&&!sourceColumns.contains(e.key))
          e.key:index<e.value.length?e.value[index]:null,
    };
  }
  String copyAt(int index)=>[
    'Symbol\t$symbol','Source\t$source','Interval\t$timeframe',
    'UTC\t${timestampAt(index)??"—"}','Replay\t$replay','Price kind\t$priceKind',
    for(final e in valuesAt(index).entries)'${e.key}\t${format(e.value)}',
  ].join('\n');

  /// Exact candle identity for navigation after an append or history prepend.
  /// Duplicate tick timestamps are possible in Range charts; ambiguous
  /// matches must not silently select another candle.
  int? locate(int selected,List<TradeCandle> current,List<int> times){
    if(selected<0||selected>=count)return null;
    final original=candles[selected];
    final stamp=selected<timestamps.length?timestamps[selected]:null;
    if(stamp==null||stamp<=0)return null;
    bool matches(int i){
      if(i>=times.length||times[i]!=stamp)return false;
      final c=current[i];
      return c.open==original.open&&c.high==original.high&&
        c.low==original.low&&c.close==original.close;
    }
    int? candidate,identity;
    var ambiguous=false,ambiguousIdentity=false;
    for(var i=0;i<current.length;i++){
      if(!matches(i))continue;
      if(candidate!=null)ambiguous=true;
      candidate=i;
      if(identical(current[i],original)){
        if(identity!=null)ambiguousIdentity=true;
        identity=i;
      }
    }
    if(identity!=null)return ambiguousIdentity?null:identity;
    return ambiguous?null:candidate;
  }

  void _validateRange(int start,int end){
    if(start<0||end<start||end>=count)throw RangeError('Invalid revealed range');
  }

  ({int count,double open,double high,double low,double close,double? changePercent})
      statistics(int start,int end,{bool source=false}){
    _validateRange(start,end);
    if(source&&!hasSourcePrices)throw StateError('No aligned source prices');
    final bars=source?sourceCandles!:candles;
    var high=double.negativeInfinity,low=double.infinity;
    for(var i=start;i<=end;i++){
      high=math.max(high,bars[i].high);
      low=math.min(low,bars[i].low);
    }
    final open=bars[start].open,close=bars[end].close;
    return (count:end-start+1,open:open,high:high,low:low,close:close,
      changePercent:open!=0&&open.isFinite&&close.isFinite?(close/open-1)*100:null);
  }

  static String _csvCell(String value)=>'"'+value.replaceAll('"','""')+'"';
  static String _csvNumber(double? value)=>value!=null&&value.isFinite?value.toString():'';

  /// Only the selected revealed snapshot, with missing values left blank.
  /// Cap clipboard export size explicitly rather than silently truncating.
  String csv(int start,int end){
    _validateRange(start,end);
    if(end-start+1>maxExportRows)throw RangeError('Export limit exceeded');
    final columns=[...baseColumns,if(hasSourcePrices)...sourceColumns,
      ...series.keys.where((k)=>!baseColumns.contains(k)&&!sourceColumns.contains(k))];
    final out=StringBuffer();
    out.writeln(['Symbol','Source','Interval','Price kind','Replay','UTC',...columns]
      .map(_csvCell).join(','));
    for(var i=start;i<=end;i++){
      final values=valuesAt(i);
      out.writeln([symbol,source,timeframe,priceKind,replay.toString(),timestampAt(i)??'',
        for(final k in columns)_csvNumber(values[k])].map(_csvCell).join(','));
    }
    return out.toString();
  }
}
).hasMatch(stamp))return const [];
    final date=DateTime.tryParse(stamp);
    if(date==null||!date.isUtc)return const [];
    // DateTime.parse accepts overflow dates; require exact calendar fields.
    final canonical=date.toIso8601String();
    if(canonical.substring(0,19)!=stamp.substring(0,19))return const [];
    final ms=date.millisecondsSinceEpoch;
    return List.unmodifiable([for(var i=0;i<timestamps.length;i++)
      if(timestamps[i]>0&&timestamps[i]==ms)i]);
  }

  /// Compare two revealed bars, keeping missing series values as null.
  Map<String,({double? first,double? second,double? delta})> compare(int first,int second){
    final a=valuesAt(first),b=valuesAt(second);
    return Map.unmodifiable({for(final key in a.keys)
      key:(first:a[key],second:b[key],
        delta:a[key]!=null&&b[key]!=null&&a[key]!.isFinite&&b[key]!.isFinite
          ? b[key]!-a[key]!:null)});
  }
  Map<String,double?> valuesAt(int index){
    RangeError.checkValidIndex(index,candles);
    final c=candles[index];
    final previous=index>0?candles[index-1].close:null;
    final change=previous!=null&&previous.isFinite?c.close-previous:null;
    return {
      'Open':c.open,'High':c.high,'Low':c.low,'Close':c.close,
      'Change':change,'Change %':change!=null&&previous!=0?change/previous!*100:null,
      if(hasSourcePrices)...{
        'Source Open':sourceCandles![index].open,
        'Source High':sourceCandles![index].high,
        'Source Low':sourceCandles![index].low,
        'Source Close':sourceCandles![index].close,
      },
      for(final e in series.entries)
        if(!baseColumns.contains(e.key)&&!sourceColumns.contains(e.key))
          e.key:index<e.value.length?e.value[index]:null,
    };
  }
  String copyAt(int index)=>[
    'Symbol\t$symbol','Source\t$source','Interval\t$timeframe',
    'UTC\t${timestampAt(index)??"—"}','Replay\t$replay','Price kind\t$priceKind',
    for(final e in valuesAt(index).entries)'${e.key}\t${format(e.value)}',
  ].join('\n');

  /// Exact candle identity for navigation after an append or history prepend.
  /// Duplicate tick timestamps are possible in Range charts; ambiguous
  /// matches must not silently select another candle.
  int? locate(int selected,List<TradeCandle> current,List<int> times){
    if(selected<0||selected>=count)return null;
    final original=candles[selected];
    final stamp=selected<timestamps.length?timestamps[selected]:null;
    if(stamp==null||stamp<=0)return null;
    bool matches(int i){
      if(i>=times.length||times[i]!=stamp)return false;
      final c=current[i];
      return c.open==original.open&&c.high==original.high&&
        c.low==original.low&&c.close==original.close;
    }
    int? candidate,identity;
    var ambiguous=false,ambiguousIdentity=false;
    for(var i=0;i<current.length;i++){
      if(!matches(i))continue;
      if(candidate!=null)ambiguous=true;
      candidate=i;
      if(identical(current[i],original)){
        if(identity!=null)ambiguousIdentity=true;
        identity=i;
      }
    }
    if(identity!=null)return ambiguousIdentity?null:identity;
    return ambiguous?null:candidate;
  }

  void _validateRange(int start,int end){
    if(start<0||end<start||end>=count)throw RangeError('Invalid revealed range');
  }

  ({int count,double open,double high,double low,double close,double? changePercent})
      statistics(int start,int end,{bool source=false}){
    _validateRange(start,end);
    if(source&&!hasSourcePrices)throw StateError('No aligned source prices');
    final bars=source?sourceCandles!:candles;
    var high=double.negativeInfinity,low=double.infinity;
    for(var i=start;i<=end;i++){
      high=math.max(high,bars[i].high);
      low=math.min(low,bars[i].low);
    }
    final open=bars[start].open,close=bars[end].close;
    return (count:end-start+1,open:open,high:high,low:low,close:close,
      changePercent:open!=0&&open.isFinite&&close.isFinite?(close/open-1)*100:null);
  }

  static String _csvCell(String value)=>'"'+value.replaceAll('"','""')+'"';
  static String _csvNumber(double? value)=>value!=null&&value.isFinite?value.toString():'';

  /// Only the selected revealed snapshot, with missing values left blank.
  /// Cap clipboard export size explicitly rather than silently truncating.
  String csv(int start,int end){
    _validateRange(start,end);
    if(end-start+1>maxExportRows)throw RangeError('Export limit exceeded');
    final columns=[...baseColumns,if(hasSourcePrices)...sourceColumns,
      ...series.keys.where((k)=>!baseColumns.contains(k)&&!sourceColumns.contains(k))];
    final out=StringBuffer();
    out.writeln(['Symbol','Source','Interval','Price kind','Replay','UTC',...columns]
      .map(_csvCell).join(','));
    for(var i=start;i<=end;i++){
      final values=valuesAt(i);
      out.writeln([symbol,source,timeframe,priceKind,replay.toString(),timestampAt(i)??'',
        for(final k in columns)_csvNumber(values[k])].map(_csvCell).join(','));
    }
    return out.toString();
  }
}
