import 'dart:collection';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

PineBrokerConfig config(bool close)=>PineBrokerConfig(initialCapital:10000,
  defaultQty:1,pointValue:1,minTick:1,processOnClose:close);
TradeCandle bar(int i,double o,double h,double l,double c)=>TradeCandle(o,h,l,c,timestampMs:i*60000);
String script(bool close)=>'''//@version=6
strategy("Broker test", pyramiding=0, process_orders_on_close=$close, initial_capital=10000)
if bar_index == 0
    strategy.entry("L",strategy.long)
    strategy.exit("X","L",stop=95,limit=105)
plot(strategy.position_size)
plot(strategy.position_avg_price)
plot(strategy.closedtrades)
plot(strategy.closedtrades.exit_price(0))''';
class _Poison extends ListBase<TradeCandle>{
  _Poison(this.data,this.cutoff);
  final List<TradeCandle> data;final int cutoff;
  @override int get length=>data.length;
  @override set length(int n)=>throw UnsupportedError('readonly');
  @override TradeCandle operator[](int i){if(i>=cutoff)throw StateError('future read');return data[i];}
  @override void operator[]=(int i,TradeCandle v)=>throw UnsupportedError('readonly');
}
void main(){

  // Matches the twelve modes of pine_broker_fractional_tick_capture_v1.pine.
  // Until TradingView evidence arrives, only assert explicit rejection,
  // never invent a rounded expected price or a closed trade.
  for(var mode=0;mode<12;mode++){
    final isLong=mode<6,isStop=mode%6<3;
    final fraction=[0.25,0.5,0.75][mode%3];
    test('fractional reference mode $mode: fail closed pending TradingView log',(){
      final budget=PineRuntimeBudget();
      final broker=PineBrokerEmulator(config(true),budget);
      try{
        broker.beginBar(0,bar(0,100,101,99,100));
        broker.entry('E',isLong?PineBrokerDirection.long:PineBrokerDirection.short,1);
        final requested=100+(isLong==isStop?-1:1)*(10+fraction);
        expect(()=>broker.exit('X','E',isStop?requested:null,isStop?null:requested),
          throwsA(isA<PineRuntimeException>()
            .having((e)=>e.code,'code','broker_exit_tick')
            .having((e)=>e.message,'original price',contains('$requested'))
            .having((e)=>e.message,'tick',contains('minTick=1'))
            .having((e)=>e.message,'candle',contains('candle=1'))
            .having((e)=>e.message,'no rounding',contains('no rounding applied'))));
        expect(broker.snapshot.closedTrades,isEmpty);
        expect(broker.snapshot.pendingExit,isNull);
      }finally{budget.stop();}
    });
  }

  test('BR07 win/loss counters equal the complete ledger, including breakeven and isolated rewind',(){
    const source='''//@version=6
strategy("Ledger counts", pyramiding=0, process_orders_on_close=true, initial_capital=10000)
if strategy.position_size == 0
    strategy.entry("L",strategy.long)
    strategy.exit("X","L",stop=95,limit=105)
plot(strategy.wintrades)
plot(strategy.losstrades)
plot(strategy.closedtrades)''';
    final p=PineV6LanguageProgram.compile(source,brokerConfig:config(true));
    final r=p.newInstance(),other=p.newInstance();
    try{
      final rows=<TradeCandle>[bar(0,100,101,99,100)];
      for(var i=1;i<=1000;i++){
        rows.add(i.isOdd?bar(i,100,106,99,100):bar(i,100,101,94,100));
      }
      r.rebuild(rows,rows.length);
      final ledger=r.brokerSnapshot!.closedTrades;
      expect(ledger.length,1000);
      expect(r.outputs[0].values.last,ledger.where((t)=>t.profit>0).length);
      expect(r.outputs[1].values.last,ledger.where((t)=>t.profit<0).length);
      expect(r.outputs[2].values.last,1000);
      expect(r.outputs[0].values.last,500);
      expect(r.outputs[1].values.last,500);
      final original=r.outputs.map((p)=>p.values.toList()).toList();
      other.rebuild(rows,2);
      r.rebuild(_Poison(rows,3),3);
      expect(r.outputs[0].values.last,1);
      expect(r.outputs[1].values.last,1);
      expect(other.outputs[0].values.last,1);
      expect(other.outputs[1].values.last,0);
      r.rebuild(rows,rows.length);
      expect(r.outputs.map((p)=>p.values.toList()).toList(),original);
      final b=PineBrokerEmulator(config(true),PineRuntimeBudget());
      b.beginBar(0,bar(0,100,101,99,100));b.entry('L',PineBrokerDirection.long,1);
      b.exit('X','L',100,105);b.endBar();
      expect(b.snapshot.closedTrades.single.profit,0);
      expect(b.member('strategy.wintrades'),0);expect(b.member('strategy.losstrades'),0);
      expect(b.member('strategy.closedtrades'),1);
    }finally{r.close();other.close();}
  });
  test('BR04 no retroactive bracket: on-close versus next open and observable timing',(){
    final bars=[bar(0,100,110,90,100),bar(1,103,104,101,102),bar(2,102,106,99,104)];
    for(final close in [true,false]){
      final p=PineV6LanguageProgram.compile(script(close),brokerConfig:config(close));
      final r=p.newInstance();
      try{
        r.rebuild(bars,3);
        final v=r.outputs.map((x)=>x.values).toList();
        expect(v,[[0,1,0],[null,close?100:103,null],[0,0,1],[null,null,105]]);
        final t=r.brokerSnapshot!.closedTrades.single;
        expect(t.entryPrice,close?100:103);expect(t.exitPrice,105);
        expect(t.entryBar,close?0:1);expect(t.exitBar,2);
        expect(t.profit,close?5:2);
        final first=r.brokerSnapshot!;
        r.rebuild(_Poison(bars,1),1);
        expect(r.brokerSnapshot!.closedTrades,isEmpty);
        r.rebuild(_Poison(bars,3),3);
        expect(r.brokerSnapshot!.closedTrades,first.closedTrades);
        expect(r.brokerSnapshot!.fills,first.fills);
      }finally{r.close();}
    }
  });
  test('BR01 BR03 long and short paths and gap fills',(){
    for(final isLong in [true,false]){
      final source=script(true).replaceAll('strategy.long',isLong?'strategy.long':'strategy.short')
        .replaceAll('stop=95,limit=105',isLong?'stop=95,limit=105':'stop=105,limit=95');
      final p=PineV6LanguageProgram.compile(source,brokerConfig:config(true));
      for(final pair in [(bar(1,100,107,90,101),isLong?105:105),
        (bar(1,100,110,93,101),isLong?95:95),(bar(1,90,92,88,90),90),(bar(1,110,112,108,110),110)]){
        final r=p.newInstance();
        try{r.rebuild([bar(0,100,101,99,100),pair.$1],2);
          final t=r.brokerSnapshot!.closedTrades.single;expect(t.exitPrice,pair.$2);
          expect(t.profit,(pair.$2-100)*(isLong?1:-1));
          expect(r.brokerSnapshot!.fills.length,2);
        }finally{r.close();}
      }
    }
  });
  test('BR02 equal-distance ambiguous path rejects; failed replay preserves prior state',(){
    final p=PineV6LanguageProgram.compile(script(true),brokerConfig:config(true));
    final r=p.newInstance();
    try{
      final bars=[bar(0,100,101,99,100),bar(1,100,110,90,100)];
      r.rebuild(bars,1);
      expect(()=>r.rebuild(bars,2),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','unsupported_broker_tie')));
      expect(r.completedBars,1);expect(r.brokerSnapshot!.size,1);
    }finally{r.close();}
  });
  test('BR05 same direction no add, reversal isolated, explicit unsupported config rejects',(){
    const src='''//@version=6
strategy("Reverse", pyramiding=0, process_orders_on_close=true, initial_capital=10000)
if bar_index < 2
    strategy.entry("L",strategy.long)
if bar_index == 2
    strategy.entry("S",strategy.short,qty=2)
plot(strategy.position_size)''';
    final p=PineV6LanguageProgram.compile(src,brokerConfig:config(true));
    final r=p.newInstance(),other=p.newInstance();
    try{
      final rows=[bar(0,100,101,99,100),bar(1,101,102,100,101),bar(2,102,103,101,102)];
      r.rebuild(rows,3);other.rebuild(rows,1);
      expect(r.outputs.single.values,[0,1,1]);expect(r.brokerSnapshot!.size,-2);
      expect(r.brokerSnapshot!.closedTrades.single.profit,2);
      expect(other.brokerSnapshot!.size,1);expect(other.brokerSnapshot!.closedTrades,isEmpty);
      expect(()=>PineV6LanguageProgram.compile(src.replaceAll('pyramiding=0','pyramiding=2'),brokerConfig:config(true)),throwsA(isA<PineRuntimeException>()));
      expect(()=>PineV6LanguageProgram.compile(src),throwsA(isA<PineRuntimeException>()));
    }finally{r.close();other.close();}
  });
  test('BR06 bracket modification, wrong entry ID ignored, unsupported partial exit gated',(){
    final b=PineBrokerEmulator(config(true),PineRuntimeBudget());
    b.beginBar(0,bar(0,100,101,99,100));b.entry('L',PineBrokerDirection.long,1);
    b.exit('X','wrong',95,105);b.endBar();
    expect(b.snapshot.pendingExit,isNull);
    b.beginBar(1,bar(1,100,101,99,100));b.exit('X','L',95,110);b.exit('X','L',98,110);b.endBar();
    b.beginBar(2,bar(2,100,103,97,99));b.endBar();
    expect(b.snapshot.closedTrades.single.exitPrice,98);
    expect(()=>PineV6LanguageProgram.compile(script(true).replaceAll('stop=95','qty=0.5,stop=95'),brokerConfig:config(true)),throwsA(isA<PineRuntimeException>()));
  });
}
