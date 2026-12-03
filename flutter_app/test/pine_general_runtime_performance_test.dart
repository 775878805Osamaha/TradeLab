import 'dart:collection';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
class Poison extends ListBase<TradeCandle>{
  Poison(this.data,this.cutoff);
  final List<TradeCandle> data;final int cutoff;
  int reads=0;
  @override int get length=>data.length;
  @override set length(int n)=>throw UnsupportedError('readonly');
  @override TradeCandle operator[](int i){if(i>=cutoff)throw StateError('future read');reads++;return data[i];}
  @override void operator[]=(int i,TradeCandle b)=>throw UnsupportedError('readonly');
}
const script='''//@version=6
indicator("General 50k")
var float running=0.0
running += close
plot(running,"sum")
plot(ta.ema(close,20),"ema")
plot(close[1],"previous")''';
PineChartExecutionSession session()=>PineChartExecutionSession(source:script,context:PineExecutionContext(timeframePeriod:'1',isStandard:true));
void main(){
  test('50k general engine: actual EMA oracle, linear reads, isolated instances and deterministic rewind',(){
    final rows=[for(var i=0;i<50000;i++)TradeCandle(100.0+i%101,101.0+i%101,99.0+i%101,100.0+i%101,timestampMs:i*60000,volume:1)];
    final a=session(),b=session();
    final total=Stopwatch()..start();
    try{
      final input=Poison(rows,50000);
      final rebuild=Stopwatch()..start();a.replacePrefix(input,50000);rebuild.stop();
      final original=a.snapshot(),sum=original.plots[0].values,ema=original.plots[1].values,prev=original.plots[2].values;
      expect(input.reads,100000,reason:'one validation and one execution read per revealed bar');
      expect(original.completedBars,50000);
      double running=0,seed=0;double? expected;
      for(var i=0;i<rows.length;i++){
        final c=rows[i].close;running+=c;
        expect(sum[i],running);expect(prev[i],i==0?null:rows[i-1].close);
        if(i<20){seed+=c;if(i==19)expected=seed/20;}
        else{expected=(2/21)*c+(1-2/21)*expected!;}
        if(expected==null){expect(ema[i],isNull);}else{expect((ema[i]!-expected).abs(),lessThanOrEqualTo(1e-9),reason:'EMA oracle $i');}
      }
      const limits=PineRuntimeLimits();
      expect(original.workSteps,lessThanOrEqualTo(limits.maxSteps));
      expect(original.storedValues,lessThanOrEqualTo(limits.maxStoredValues));
      b.replacePrefix(Poison(rows,123),123);
      final rewind=Stopwatch()..start();a.replacePrefix(Poison(rows,10000),10000);rewind.stop();
      expect(a.snapshot().plots[0].values,sum.take(10000).toList());
      expect(b.snapshot().completedBars,123);
      expect(b.snapshot().plots[0].values,sum.take(123).toList());
      final append=Stopwatch()..start();
      for(var i=10000;i<50000;i++){a.advance(rows[i]);}
      append.stop();
      final replay=a.snapshot();
      for(var c=0;c<3;c++){expect(replay.plots[c].values,original.plots[c].values);}
      expect(replay.display.events.length,original.display.events.length);
      expect(replay.workSteps,original.workSteps);expect(replay.storedValues,original.storedValues);
      total.stop();
      print('PINE_STAGE7_50K '+jsonEncode({'bars':50000,'rebuildMs':rebuild.elapsedMilliseconds,
        'rewindMs':rewind.elapsedMilliseconds,'append40000Ms':append.elapsedMilliseconds,
        'wallMs':total.elapsedMilliseconds,'steps':original.workSteps,'storedValues':original.storedValues,
        'sourceReads':input.reads,'events':original.display.events.length}));
    }finally{a.close();b.close();}
  });
  test('idle Replay pause is not charged as CPU, actual deadline still enforced',() async {
    final p=PineV6LanguageProgram.compile(script,preferGeneral:true,enableDisplay:true);
    final r=p.newInstance(limits:const PineRuntimeLimits(timeout:Duration(milliseconds:500)));
    const a=TradeCandle(1,2,0,1,timestampMs:0),b=TradeCandle(2,3,1,2,timestampMs:60000);
    try{
      r.advance(a);
      await Future<void>.delayed(const Duration(milliseconds:650));
      r.advance(b);
      expect(r.outputs.first.values,[1,3]);
      expect(r.budget.activeElapsed,const TypeMatcher<Duration>().having((d)=>d.inMilliseconds,'active ms',lessThan(500)));
    }finally{r.close();}
    final expired=p.newInstance(limits:const PineRuntimeLimits(timeout:Duration.zero));
    try{expect(()=>expired.advance(a),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','timeout')));}
    finally{expired.close();}
  });
}
