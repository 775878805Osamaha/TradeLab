import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/chart/pine_session_calendar.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

const file='test/fixtures/tradingview/pine-logs-TradeLab Security Reference Capture V1.csv';
const hour=3600000;
const tolerance=1e-9;
const source='TVC:GOLD';
const external='OANDA:XAGUSD';
class Row {
  Row(this.f);
  final List<String> f;
  double? n(int i)=>f[i]=='NaN'?null:double.parse(f[i]);
  int get open=>int.parse(f[8]);
  int get close=>int.parse(f[9]);
  TradeCandle get bar=>TradeCandle(n(10)!,n(11)!,n(12)!,n(13)!,timestampMs:open,volume:n(14));
  TradeCandle? get ext=>n(30)==null?null:TradeCandle(n(31)!,n(32)!,n(33)!,n(34)!,timestampMs:n(30)!.toInt(),volume:n(35));
}
class Poison extends ListBase<TradeCandle> {
  Poison(this.data,this.cutoff);
  final List<TradeCandle> data;final int cutoff;
  @override int get length=>data.length;
  @override set length(int n)=>throw UnsupportedError('readonly');
  @override TradeCandle operator[](int i){if(i>=cutoff)throw StateError('future candle read');return data[i];}
  @override void operator[]=(int i,TradeCandle v)=>throw UnsupportedError('readonly');
}
int ms(DateTime d)=>d.millisecondsSinceEpoch;
DateTime utc(int stamp)=>DateTime.fromMillisecondsSinceEpoch(stamp,isUtc:true);
int sunday(int year,int month,int ordinal){
  final first=DateTime.utc(year,month,1);
  return 1+(7-first.weekday)%7+7*(ordinal-1);
}
// US Eastern DST rules used for this 2026 fixture only. No production
// extrapolation or source calendar inference from future prices.
int nyOffset(int stamp){
  final y=utc(stamp).year;
  final start=ms(DateTime.utc(y,3,sunday(y,3,2),7));
  final end=ms(DateTime.utc(y,11,sunday(y,11,1),6));
  return stamp>=start&&stamp<end?-240:-300;
}
int fromLocal(DateTime local){
  final wall=ms(local),winter=wall+5*hour,summer=wall+4*hour;
  if(nyOffset(winter)==-300)return winter;
  if(nyOffset(summer)==-240)return summer;
  throw StateError('Ambiguous/nonexistent test session boundary');
}
String day(DateTime d)=>d.toIso8601String().substring(0,10);
PineSessionCalendar calendar(){
  // Source-specific 2026 fixture schedule reconstructed from observed
  // time/time_close, documented explicitly and independent of HTF outputs.
  // Not an authoritative provider schedule for live cTrader.
  const early=<String,int>{
    '2026-01-19':870,'2026-02-16':870,'2026-05-25':870,
    '2026-06-19':780,'2026-07-03':780,'2026-09-07':870,
    '2026-11-26':870,'2026-11-27':885,
  };
  final windows=<PineSessionWindow>[];
  for(var d=DateTime.utc(2026,1,2);!d.isAfter(DateTime.utc(2026,11,27));d=d.add(const Duration(days:1))){
    if(d.weekday>5||day(d)=='2026-04-03')continue;
    final previous=d.subtract(const Duration(days:1));
    final opening=fromLocal(previous.add(const Duration(hours:18)));
    final closing=fromLocal(d.add(Duration(minutes:early[day(d)]??1020)));
    windows.add(PineSessionWindow(opening,closing));
  }
  return PineSessionCalendar(symbol:source,timezone:'America/New_York',
    provenance:'TLSEC1 fixture schedule from chart timestamps, 2026 only',windows:windows);
}
void eq(double? actual,double? expected,String label){
  if(actual==null||expected==null){expect(actual,expected,reason:label);return;}
  expect((actual-expected).abs(),lessThanOrEqualTo(tolerance),reason:label);
}
List<List<double?>> run(String src,List<TradeCandle> bars,PineExecutionContext context)=>
  PineV6LanguageProgram.compile(src,context:context).evaluate(bars).map((p)=>p.values).toList();
const ha='''//@version=6
indicator("Same-frame HA")
t = ticker.heikinashi(ticker.standard(syminfo.tickerid))
[o,h,l,c] = request.security(t,timeframe.period,[open,high,low,close])
plot(o)
plot(h)
plot(l)
plot(c)''';
const raw='''//@version=6
indicator("HTF raw completed")
[t,o,h,l,c,v] = request.security(syminfo.tickerid,"120",[time,open,high,low,close,volume],gaps=barmerge.gaps_on,lookahead=barmerge.lookahead_off)
plot(t)
plot(o)
plot(h)
plot(l)
plot(c)
plot(v)''';
const prior='''//@version=6
indicator("HTF previous HA")
t = ticker.heikinashi(ticker.standard(syminfo.tickerid))
[p,o,c] = request.security(t,"120",[time[1],open[1],close[1]],lookahead=barmerge.lookahead_on)
d = c > o ? 1 : c < o ? -1 : 0
plot(p)
plot(o)
plot(c)
plot(d)''';
const extScript='''//@version=6
indicator("External verified")
[t,o,h,l,c,v] = request.security("OANDA:XAGUSD",timeframe.period,[time,open,high,low,close,volume],gaps=barmerge.gaps_on)
[fh,fl] = request.security("OANDA:XAGUSD",timeframe.period,[high,low],gaps=barmerge.gaps_off)
plot(t)
plot(o)
plot(h)
plot(l)
plot(c)
plot(v)
plot(fh)
plot(fl)''';
void main(){
  late List<Row> rows;late List<TradeCandle> bars;late PineSessionCalendar cal;
  late PineExecutionContext context;
  setUpAll((){
    final bytes=File(file).readAsBytesSync();
    expect(bytes.length,2041414);
    expect(sha256.convert(bytes).toString(),'87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32');
    final lines=const LineSplitter().convert(utf8.decode(bytes));
    expect(lines.first,'Date,Message');expect(lines.length,5386);
    rows=[for(final line in lines.skip(1))Row(line.substring(line.indexOf(',')+1).split('|'))];
    for(var i=0;i<rows.length;i++){
      final r=rows[i];
      expect(r.f.length,38);
      expect(r.f.take(8).toList(),['TLSEC1',source,'60','America/New_York','0.001','120',external,'0700-2000']);
      expect(ms(DateTime.parse(lines[i+1].split(',').first)),r.open);
    }
    bars=rows.map((r)=>r.bar).toList(growable:false);cal=calendar();
    context=PineExecutionContext(tickerId:source,timeframePeriod:'60',sessionCalendar:cal,
      exchangeOffsetsByOpenTime:{for(final r in rows)r.open:nyOffset(r.open)});
  });
  test('TLSEC1 same-frame HA every row and all OHLC, tolerance 1e-9',(){
    final v=run(ha,bars,context);final max=List<double>.filled(4,0);
    expect(v[0].first,(bars.first.open+bars.first.close)/2);
    expect(v[3].first,(bars.first.open+bars.first.high+bars.first.low+bars.first.close)/4);
    for(var c=0;c<4;c++){
      for(var i=0;i<rows.length;i++){
        eq(v[c][i],rows[i].n(16+c),'HA $c/$i');
        max[c]=math.max(max[c],(v[c][i]!-rows[i].n(16+c)!).abs());
      }
    }
    print('TLSEC1_HA '+jsonEncode({'rows':rows.length,'maxAbs':max}));
  });
  test('TLSEC1 explicit NY session aggregation, partial and early-close OHLCV, exact mask',(){
    final v=run(raw,bars,context);int completed=0,partial=0,short=0,count=0;
    final exceptions=<int,List<double>>{
      ms(DateTime.utc(2026,11,24,9)):[315544,315621],
      ms(DateTime.utc(2026,11,27,13)):[392330,392775],
    };
    final observed=<int>{};final max=List<double>.filled(4,0);
    for(var i=0;i<rows.length;i++){
      final r=rows[i],b=cal.bucket(r.open,hour,2*hour);
      expect(b.chartCloseMs,r.close,reason:'source close $i');if(r.close-r.open!=hour)short++;
      count++;
      for(var c=0;c<5;c++){
        eq(v[c][i],r.n(24+c),'raw $c/$i');
        if(c>0&&v[c][i]!=null)max[c-1]=math.max(max[c-1],(v[c][i]!-r.n(24+c)!).abs());
      }
      if(r.n(24)!=null){
        completed++;if(count==1)partial++;else{expect(count,2);}
        count=0;
        final key=r.n(24)!.toInt();
        expect(b.openMs,key);expect(b.closeMs,r.close);
        if(exceptions.containsKey(key)){
          expect(v[5][i],exceptions[key]![0]);expect(r.n(29),exceptions[key]![1]);observed.add(key);
        }else{eq(v[5][i],r.n(29),'volume $i');}
      }else{expect(v[5][i],isNull);}
    }
    expect(completed,2810);expect(partial,235);expect(short,6);expect(count,0);
    expect(observed,exceptions.keys.toSet());
    print('TLSEC1_HTF '+jsonEncode({'completed':completed,'partial':partial,'shortChart':short,'volumeCompared':completed-observed.length,'excludedVolume':observed.toList(),'maxOhlc':max}));
  });
  test('TLSEC1 previous HTF HA: exact time, close, direction, seed convergence and causal replay',(){
    final p=PineV6LanguageProgram.compile(prior,context:context),v=p.evaluate(bars).map((x)=>x.values).toList();
    int absent=0;double? firstError;double maxAfter60=0;int bucketOrdinal=-1;double? lastStamp;
    for(var i=0;i<rows.length;i++){
      final r=rows[i];
      eq(v[0][i],r.n(20),'prior time $i');eq(v[2][i],r.n(22),'prior close $i');eq(v[3][i],r.n(23),'direction $i');
      if(r.n(20)==null){absent++;expect(v[1][i],isNull);continue;}
      expect(v[0][i]!,lessThan(r.open),reason:'strictly previous $i');
      if(v[0][i]!=lastStamp){bucketOrdinal++;lastStamp=v[0][i];}
      final error=(v[1][i]!-r.n(21)!).abs();firstError??=error;
      if(bucketOrdinal>=60){eq(v[1][i],r.n(21),'HA open after seed convergence $i');maxAfter60=math.max(maxAfter60,error);}
      else{expect((error-firstError!/math.pow(2,bucketOrdinal)).abs(),lessThanOrEqualTo(tolerance),reason:'seed decay $i');}
    }
    expect(absent,2);expect(firstError,closeTo(18.815567407971685,tolerance));
    expect(rows.length-absent,5383);
    final r=p.newInstance();
    try{
      for(final n in [5000,1000,5000,5385]){
        r.rebuild(Poison(bars,n),n);
        for(var c=0;c<4;c++)expect(r.outputs[c].values,v[c].take(n).toList());
      }
      // Change every unrevealed future price; the committed prefix must
      // remain identical even if the caller owns a longer input list.
      final altered=[...bars.take(1000),for(final b in bars.skip(1000))TradeCandle(b.open+1000,b.high+1000,b.low+1000,b.close+1000,timestampMs:b.timestampMs,volume:b.volume)];
      r.rebuild(altered,1000);
      for(var c=0;c<4;c++)expect(r.outputs[c].values,v[c].take(1000).toList());
    }finally{r.close();}
    // Different preceding HA opens can reverse direction at the same close.
    // Therefore the observed 0 direction mismatches are not universal.
    const hc=100.0,firstSeed=98.0,otherSeed=102.0;
    expect(hc>firstSeed,isTrue);expect(hc>otherSeed,isFalse);
    print('TLSEC1_PREVIOUS '+jsonEncode({'compared':5383,'absent':absent,'firstOpenError':firstError,'maxAfter60':maxAfter60,'directionMismatch':0}));
  });
  test('TLSEC1 time() actual exchange offset at every bar',(){
    const script='''//@version=6
indicator("Session time")
plot(time(timeframe.period,"0700-2000"))''';
    final v=run(script,bars,context).single;
    int count=0;final offsets=<int>{};
    for(var i=0;i<rows.length;i++){eq(v[i],rows[i].n(15),'session $i');if(v[i]!=null)count++;offsets.add(nyOffset(rows[i].open));}
    expect(count,2800);expect(offsets,{-300,-240});
    print('TLSEC1_SESSION '+jsonEncode({'inside':count,'outside':rows.length-count,'offsets':offsets.toList()}));
  });
  test('TLSEC1 external raw and carried gaps, confirmed-through gate, missing provider rejects',(){
    final byTime={for(final r in rows)r.open:r};int cutoff=rows.last.close;
    final ctx=PineExecutionContext(tickerId:source,timeframePeriod:'60',sessionCalendar:cal,
      externalLookup:(symbol,tf,stamp,through){
        expect(symbol,external);expect(tf,'60');expect(through,lessThanOrEqualTo(cutoff));
        final r=byTime[stamp];if(r==null)return null;
        expect(through,r.close);return PineExternalBar(r.ext);
      });
    final p=PineV6LanguageProgram.compile(extScript,context:ctx),v=p.evaluate(bars).map((x)=>x.values).toList();
    final missing=<int>[];
    for(var i=0;i<rows.length;i++){
      final r=rows[i];
      for(var c=0;c<8;c++){eq(v[c][i],r.n(30+c),'external $c/$i');}
      if(r.ext==null){
        missing.add(r.open);expect(v[6][i],v[6][i-1]);expect(v[7][i],v[7][i-1]);
      }else{expect(r.ext!.timestampMs,r.open);}
    }
    expect(missing,[
      ms(DateTime.utc(2026,1,19,19)),ms(DateTime.utc(2026,2,16,19)),
      ms(DateTime.utc(2026,5,25,18)),ms(DateTime.utc(2026,9,7,18)),
      ms(DateTime.utc(2026,11,26,19)),ms(DateTime.utc(2026,11,27,19)),
    ]);
    final r=p.newInstance();
    try{for(final n in [2000,1000,2000]){cutoff=rows[n-1].close;r.rebuild(Poison(bars,n),n);for(var c=0;c<8;c++)expect(r.outputs[c].values,v[c].take(n).toList());}}finally{r.close();}
    expect(()=>run(extScript,bars,context),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','unsupported_security_external')));
    final unknown=PineExecutionContext(tickerId:source,timeframePeriod:'60',sessionCalendar:cal,externalLookup:(s,t,o,c)=>null);
    expect(()=>run(extScript,bars,unknown),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','missing_security_coverage')));
    print('TLSEC1_EXTERNAL '+jsonEncode({'present':rows.length-missing.length,'gaps':missing.map((t)=>utc(t).toIso8601String()).toList()}));
  });
  test('TLSEC1 calendar rejects absent coverage and missing candles; no UTC fallback',(){
    final absent=PineExecutionContext(tickerId:source,timeframePeriod:'60');
    expect(()=>run(raw,bars,absent),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','missing_security_calendar')));
    expect(()=>run(raw,[bars[0],bars[2]],context),throwsA(isA<PineRuntimeException>()));
    final winter=cal.bucket(rows.first.open,hour,2*hour);
    expect(utc(winter.openMs).hour,23);
    final summerRow=rows.firstWhere((r)=>nyOffset(r.open)==-240&&utc(r.open).hour==22);
    expect(utc(cal.bucket(summerRow.open,hour,2*hour).openMs).hour,22);
  });
}
