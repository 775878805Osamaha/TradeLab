import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/candle_prefix.dart';
import 'package:tradelab_flutter/chart/chart_revealed_cache.dart';
import 'package:tradelab_flutter/chart/chart_replay_study.dart';
import 'package:tradelab_flutter/chart/chart_heikin_ashi_cache.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_sma.dart';
import 'package:tradelab_flutter/chart/chart_ema.dart';
import 'package:tradelab_flutter/chart/chart_supertrend.dart';
import 'package:tradelab_flutter/chart/chart_bollinger.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  final source = List.generate(150, (i) {
    final p = 100.0 + (i % 17) * 2 + i * .03;
    return TradeCandle(p,p+3,p-2,p+1);
  });
  test('verified live appends retain generation and replacement resets all series',(){
    final generation=Object(),replacementGeneration=Object();
    final first=source.take(50).toList(),extended=source.take(100).toList();
    for(final study in ChartStudy.values){
      final cache=ChartReplayStudy();
      final before=cache.valuesFor(first,generation,study,study.defaults);
      final after=cache.valuesFor(extended,generation,study,study.defaults);
      expect(cache.processedBars,100);
      final expected=ChartStudyEngine.calculate(extended,study);
      for(var j=0;j<after.length;j++){
        expect(after[j].values,expected[j].values);
        expect(before[j].values,expected[j].values.take(50).toList());
      }
      final prepended=[TradeCandle(80,85,75,82),...extended];
      final changed=cache.valuesFor(prepended,replacementGeneration,study,study.defaults);
      final exact=ChartStudyEngine.calculate(prepended,study);
      for(var j=0;j<changed.length;j++){expect(changed[j].values,exact[j].values);}
    }
  });
  test('Heikin Ashi append transform preserves snapshots and resets on older history',(){
    final cache=ChartHeikinAshiCache(),generation=Object();
    List<List<double>> prices(List<TradeCandle> bars)=>bars.map((b)=>[b.open,b.high,b.low,b.close]).toList();
    final first=cache.valuesFor(source.take(30).toList(),generation);
    final snapshot=prices(first);
    for(final n in [31,32,50,150]){
      final raw=source.take(n).toList();
      final value=cache.valuesFor(raw,generation);
      final expected=ChartHeikinAshiCache().valuesFor(raw,Object());
      expect(prices(value),prices(expected));
      expect(cache.processedBars,n);
      expect(prices(first),snapshot);
    }
    expect(()=>first[30],throwsRangeError);
    final prepended=[TradeCandle(50,60,45,55),...source];
    expect(prices(cache.valuesFor(prepended,Object())),
      prices(ChartHeikinAshiCache().valuesFor(prepended,Object())));
    final hand=ChartHeikinAshiCache().valuesFor([TradeCandle(10,16,8,14),TradeCandle(14,20,12,18)],Object());
    expect(prices(hand),[[12,16,8,12],[12,20,12,16]]);
  });
  test('all eleven studies preserve every revealed value after seek and rewind', () {
    for (final study in ChartStudy.values) {
      final cache = ChartRevealedCache<List<ChartStudyLine>>();
      var calls = 0;
      for (final n in [20,80,12,80,130,55,130]) {
        final revealed = CandlePrefix(source,n);
        final result = cache.valuesFor(revealed,source,study,
          (bars) { calls++; expect(bars.length,n); return ChartStudyEngine.calculate(bars,study); },
          (v,count) => List.unmodifiable(v.map((line)=>line.prefix(count))));
        final expected = ChartStudyEngine.calculate(revealed,study);
        for (var i=0;i<result.length;i++) {
          expect(result[i].values,expected[i].values,reason: '$study at $n');
          expect(()=>result[i].values[n],throwsRangeError);
        }
      }
      expect(calls,3);
    }
  });
  test('incremental SMA and EMA match fresh calculations exactly at every seek', () {
    for (final exponential in [false,true]) {
      final cache=ChartReplayMovingAverage(exponential:exponential);
      final old=cache.valuesFor(CandlePrefix(source,20),source,12);
      for (final n in [21,22,80,15,100,100,60,150]) {
        final revealed=CandlePrefix(source,n);
        final values=cache.valuesFor(revealed,source,12);
        final expected=exponential ? ChartEma.calculate(revealed,12)
          : ChartSmaCache().valuesFor(revealed,12);
        expect(values,expected);
        expect(()=>values[n],throwsRangeError);
      }
      expect(old.length,20);
      expect(()=>old[20],throwsRangeError);
      final replacement=List<TradeCandle>.of(source.reversed);
      expect(cache.valuesFor(CandlePrefix(replacement,20),replacement,5),
        exponential ? ChartEma.calculate(CandlePrefix(replacement,20),5)
          : ChartSmaCache().valuesFor(CandlePrefix(replacement,20),5));
    }
  });
  test('cache calculation failure never publishes wrong source or parameters',(){
    final cache=ChartRevealedCache<List<int>>();
    final a=Object(),b=Object();
    expect(cache.valuesFor(source,a,1,(_)=>[1],(v,n)=>v),[1]);
    expect(()=>cache.valuesFor(source,b,2,(_)=>throw StateError('failure'),(v,n)=>v),throwsStateError);
    expect(cache.valuesFor(source,b,2,(_)=>[2],(v,n)=>v),[2]);
  });
  test('all pane studies match original calculation every bar and do not reprocess rewind',(){
    for(final study in ChartStudy.values){
      final cache=ChartReplayStudy();
      final full=ChartStudyEngine.calculate(source,study);
      List<ChartStudyLine>? old;
      for(final n in [0,1,2,5,14,15,20,21,35,80,10,90,1,150,42,150]){
        final v=cache.valuesFor(CandlePrefix(source,n),source,study,study.defaults);
        for(var j=0;j<v.length;j++){
          expect(v[j].values,full[j].values.take(n).toList(),reason:'$study / $n / $j');
          expect(v[j].argb,full[j].argb);
          expect(v[j].histogram,full[j].histogram);
          expect(()=>v[j].values[n],throwsRangeError);
        }
        if(n==20)old=v;
      }
      expect(cache.processedBars,150);
      expect(old!.first.values.length,20);
      final replacement=List<TradeCandle>.of(source.reversed);
      final v=cache.valuesFor(replacement,replacement,study,study.defaults);
      final expected=ChartStudyEngine.calculate(replacement,study);
      for(var j=0;j<v.length;j++){expect(v[j].values,expected[j].values);}
      expect(old.first.values,full.first.values.take(20).toList());
    }
  });
  test('incremental overlays match original and keep prior snapshots immutable',(){
    final b=ChartReplayBollinger(),t=ChartReplaySupertrend();
    final expectedB=ChartBollinger.calculate(source,length:7,factor:2.5);
    final expectedT=ChartSupertrend.calculate(source,length:4,factor:1.5);
    final old=b.valuesFor(CandlePrefix(source,8),source,7,2.5);
    for(final n in [0,1,4,7,8,9,50,25,150,100,150]){
      final bars=CandlePrefix(source,n);
      final bv=b.valuesFor(bars,source,7,2.5);
      final tv=t.valuesFor(bars,source,4,1.5);
      for(var j=0;j<3;j++){expect(bv.lines[j],expectedB.lines[j].take(n).toList());}
      expect(tv.up,expectedT.up.take(n).toList());
      expect(tv.down,expectedT.down.take(n).toList());
    }
    expect(b.processedBars,150);expect(t.processedBars,150);
    expect(old.basis.length,8);expect(()=>old.basis[8],throwsRangeError);
    expect(()=>b.valuesFor(source,source,1,2),throwsArgumentError);
    expect(b.valuesFor(source,source,7,2.5).basis,expectedB.basis);
  });
  test('custom settings and flat-price fixtures preserve the original warmup and values',(){
    final flat=List.generate(120,(_)=>TradeCandle(100,100,100,100));
    for(final study in ChartStudy.values){
      final p=switch(study){
        ChartStudy.macd=>(length:3,slow:8,signal:4),
        ChartStudy.awesomeOscillator=>(length:2,slow:7,signal:0),
        ChartStudy.stochastic=>(length:5,slow:2,signal:4),
        ChartStudy.dmi=>(length:3,slow:0,signal:6),
        _=>(length:5,slow:0,signal:0),
      };
      final cache=ChartReplayStudy();
      for(final bars in [source,flat]){
        final reference=ChartStudyEngine.calculate(bars,study,parameters:p);
        for(final n in [0,1,5,15,40,bars.length,10,bars.length]){
          final v=cache.valuesFor(CandlePrefix(bars,n),bars,study,p);
          for(var j=0;j<v.length;j++){
            expect(v[j].values,reference[j].values.take(n).toList(),reason:'$study / $p / $n');
          }
        }
      }
    }
  });

  test('large sequential replay processes each bar once per study',(){
    final large=List.generate(6000,(i)=>source[i%source.length]);
    for(final study in ChartStudy.values){
      final cache=ChartReplayStudy();
      for(var n=1;n<=large.length;n++){
        final values=cache.valuesFor(CandlePrefix(large,n),large,study,study.defaults);
        expect(values.first.values.length,n);
      }
      expect(cache.processedBars,large.length);
      final expected=ChartStudyEngine.calculate(large,study);
      final actual=cache.valuesFor(large,large,study,study.defaults);
      for(var j=0;j<actual.length;j++){expect(actual[j].values,expected[j].values);}
    }
  });
  test('CCI and CHOP keep bounded scratch windows with exact long-history and rewind parity',(){
    final large=List.generate(2400,(i)=>source[i%source.length]);
    for(final study in [ChartStudy.cci,ChartStudy.choppiness]){
      for(final length in [2,19,500]){
        final p=(length:length,slow:0,signal:0);
        final cache=ChartReplayStudy();
        final expected=ChartStudyEngine.calculate(large,study,parameters:p).single.values;
        List<double?>? old;
        for(final n in [0,1,501,1200,30,2400,20,2400]){
          final actual=cache.valuesFor(CandlePrefix(large,n),large,study,p).single.values;
          expect(actual,expected.take(n).toList(),reason:'$study/$length/$n');
          expect(cache.retainedWindowSamples,lessThanOrEqualTo(length));
          if(n==501)old=actual;
        }
        expect(cache.processedBars,large.length);
        expect(cache.retainedWindowSamples,length);
        expect(old,expected.take(501).toList());
        expect(()=>old![501],throwsRangeError);
        final next=cache.valuesFor(CandlePrefix(large,1),Object(),study,p);
        expect(next.single.values,[null]);
        expect(cache.retainedWindowSamples,1);
      }
    }
  });
  test('multi-line overlays hide suffix and retain numerical parity', () {
    final trend=ChartRevealedCache<ChartSupertrendValues>();
    final bands=ChartRevealedCache<ChartBollingerValues>();
    for (final n in [120,25,60,140,10]) {
      final bars=CandlePrefix(source,n);
      final t=trend.valuesFor(bars,source,10,(c)=>ChartSupertrend.calculate(c),(v,k)=>v.prefix(k));
      final b=bands.valuesFor(bars,source,20,(c)=>ChartBollinger.calculate(c),(v,k)=>v.prefix(k));
      final expected=ChartSupertrend.calculate(bars);
      expect(t.up,expected.up); expect(t.down,expected.down);
      expect(b.lines,ChartBollinger.calculate(bars).lines);
      expect(()=>b.basis[n],throwsRangeError);
    }
  });
}
