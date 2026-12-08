import 'dart:math' as math;
import '../data/tradelab_data.dart';
import 'chart_time_gap.dart';

typedef ChartDataSelection = ({int first,int last});
typedef ChartGapEvidence = ({double previousClose,double currentOpen,
  double priceGap,int? elapsedMs,int? nominalIntervals});

/// An immutable inspection window over only the currently revealed candles.
class ChartDataWindow {
  ChartDataWindow({required List<TradeCandle> candles,required List<int> timestamps,
    required Map<String,List<double?>> series,required this.symbol,required this.source,
    required this.timeframe,required this.replay,required int selected,
    this.priceKind='OHLC', List<TradeCandle>? sourceCandles, int? closedCount})
    : candles=List.unmodifiable(candles),
      closedCount=(closedCount??candles.length).clamp(0,candles.length).toInt(),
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
  /// All remaining visible rows are provisional, not finalized OHLC.
  final int closedCount;
  bool isProvisional(int index)=>index>=closedCount&&index<count;
  bool canExportRange(int start,int end)=>start>=0&&end>=start&&
    end<closedCount&&end-start+1<=maxExportRows;
  String? timestampAt(int index){
    if(index<0||index>=count||index>=timestamps.length||timestamps[index]<=0||
      timestamps[index]>8640000000000000)return null;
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
    final pattern=RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?Z$');
    if(!pattern.hasMatch(stamp))return const [];
    final date=DateTime.tryParse(stamp);
    if(date==null||!date.isUtc)return const [];
    if(date.toIso8601String().substring(0,19)!=stamp.substring(0,19))return const [];
    final ms=date.millisecondsSinceEpoch;
    return List.unmodifiable([for(var i=0;i<timestamps.length;i++)
      if(timestamps[i]>0&&timestamps[i]==ms)i]);
  }

  /// Compare two revealed bars; missing or nonfinite values have no delta.
  Map<String,({double? first,double? second,double? delta})> compare(int first,int second){
    final a=valuesAt(first),b=valuesAt(second);
    return Map.unmodifiable({for(final key in a.keys)
      key:(first:a[key],second:b[key],
        delta:a[key]!=null&&b[key]!=null&&a[key]!.isFinite&&b[key]!.isFinite
          ? b[key]!-a[key]!:null)});
  }
  String? get volumeColumn => priceKind == 'BID Range' ? null : switch (source) {
    'binance' => 'Base asset volume',
    'ctrader' => 'Broker tick count',
    _ => null,
  };
  double? volumeAt(int index) {
    if (volumeColumn == null || index < 0 || index >= closedCount ||
        (priceKind == 'Heikin-Ashi' && !hasSourcePrices)) return null;
    final value = (hasSourcePrices ? sourceCandles! : candles)[index].sourceVolume;
    return value != null && value.isFinite && value >= 0 ? value : null;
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
      if(volumeColumn case final column?) column:volumeAt(index),
      for(final e in series.entries)
        if(!baseColumns.contains(e.key)&&!sourceColumns.contains(e.key)&&e.key!=volumeColumn)
          e.key:index<e.value.length?e.value[index]:null,
    };
  }
  /// Source prices only. Time gaps are diagnostic observations, not proof
  /// of missing trades: session closures can create the same pattern.
  ChartGapEvidence? gapAt(int index){
    if(index<=0||index>=closedCount)return null;
    if(priceKind=='Heikin-Ashi'&&!hasSourcePrices)return null;
    final bars=hasSourcePrices?sourceCandles!:candles;
    final previous=bars[index-1].close,open=bars[index].open;
    final gap=open-previous;
    if(!previous.isFinite||!open.isFinite||!gap.isFinite)return null;
    int? elapsed,intervals;
    if(timestampAt(index)!=null&&timestampAt(index-1)!=null){
      final delta=timestamps[index]-timestamps[index-1];
      if(delta>=0)elapsed=delta;
    }
    // Calendar and Range bars do not have a fixed elapsed-time interval.
    final nominal=priceKind=='BID Range'?null:ChartTimeGap.nominalMs(timeframe);
    if(nominal!=null&&elapsed!=null&&elapsed>0&&elapsed%nominal==0){
      intervals=elapsed~/nominal;
    }
    return (previousClose:previous,currentOpen:open,priceGap:gap,
      elapsedMs:elapsed,nominalIntervals:intervals);
  }

  String copyAt(int index) {
    final gap = gapAt(index);
    return [
      'Symbol\t$symbol','Source\t$source','Interval\t$timeframe',
      'UTC\t${timestampAt(index)??"—"}','Replay\t$replay','Price kind\t$priceKind',
      if (isProvisional(index)) 'Candle status\tProvisional',
      for(final e in valuesAt(index).entries)'${e.key}\t${format(e.value)}',
      if (gap != null) ...[
        'Previous UTC\t${timestampAt(index - 1) ?? "—"}',
        'Previous close\t${format(gap.previousClose)}',
        if (gap.elapsedMs != null) 'Elapsed milliseconds\t${gap.elapsedMs}',
      ],
    ].join('\n');
  }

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

  /// Return a range only if every candle, not merely its two endpoints,
  /// still matches the immutable inspection snapshot. History reloads may
  /// correct an interior candle while leaving both endpoints unchanged.
  ChartDataSelection? locateSelection(ChartDataSelection selected,
      List<TradeCandle> current, List<int> times) {
    final first=selected.first,last=selected.last;
    if(first<0||last<first||last>=count||last>=timestamps.length)return null;
    final start=locate(first,current,times);
    if(start==null)return null;
    final end=first==last?start:locate(last,current,times);
    if(end==null||end-start!=last-first)return null;
    for(var i=first;i<=last;i++){
      final j=start+i-first;
      if(j>=times.length||timestamps[i]<=0||times[j]!=timestamps[i])return null;
      final a=candles[i],b=current[j];
      if(a.open!=b.open||a.high!=b.high||a.low!=b.low||a.close!=b.close)return null;
    }
    return (first:start,last:end);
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
    if(end>=closedCount)throw StateError('CSV requires fully closed candles');
    if(end-start+1>maxExportRows)throw RangeError('Export limit exceeded');
    final columns=[...baseColumns,if(hasSourcePrices)...sourceColumns,
      if(volumeColumn case final column?) column,
      ...series.keys.where((k)=>!baseColumns.contains(k)&&!sourceColumns.contains(k)&&k!=volumeColumn)];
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
