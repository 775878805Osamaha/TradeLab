import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

const path='test/fixtures/tradingview/pine-logs-TradeLab Broker Fractional Tick Reference V1.csv';
const digest='4abb9b44227bd65a01be840d3bbb1d37095092d00aefd814c1916d1b44443dfd';
void main(){
  test('TLBROKER1 real 999 candles 399 requests 398 exits, all 12 modes, exact first divergence',(){
    final bytes=File(path).readAsBytesSync();
    expect(bytes.length,184549);expect(sha256.convert(bytes).toString(),digest);
    final lines=const LineSplitter().convert(utf8.decode(bytes));
    expect(lines.first,'Date,Message');expect(lines.length,1999);
    final bars=<List<String>>[],orders=<int,List<String>>{},exits=<int,List<String>>{};
    var idle=0;
    for(final line in lines.skip(1)){
      final p=line.substring(line.indexOf(',')+1).split('|');
      if(p.length==1&&p.first=='IDLE'){idle++;continue;}
      expect(p.first,'TLBROKER1');
      if(p[1]=='BAR'){expect(p.length,10);bars.add(p);}
      else if(p[1]=='ORDER'){expect(p.length,8);expect(orders.containsKey(int.parse(p[3])),false);orders[int.parse(p[3])]=p;}
      else if(p[1]=='EXIT'){expect(p.length,11);expect(exits.containsKey(int.parse(p[3])),false);exits[int.parse(p[3])]=p;}
      else{fail('Unknown record');}
    }
    expect(bars.length,999);expect(orders.length,399);expect(exits.length,398);expect(idle,202);
    double n(String s)=>double.parse(s);
    int j(String s)=>int.parse(s);
    void eq(double actual,String expected,String label)=>expect(actual,closeTo(n(expected),1e-9),reason:label);
    final budget=PineRuntimeBudget();
    final broker=PineBrokerEmulator(const PineBrokerConfig(initialCapital:1000000,defaultQty:1,
      pointValue:1,minTick:0.001,processOnClose:true,verifiedFractionalExitCrossing:true),budget);
    var sequence=0,seen=0,requestBar=-1,gap=0,intrabar=0;
    final modeCounts=List<int>.filled(12,0);
    try{
      for(var i=0;i<bars.length;i++){
        final p=bars[i],time=j(p[3]);
        expect(j(p[2]),i);
        final b=TradeCandle(n(p[4]),n(p[5]),n(p[6]),n(p[7]),timestampMs:time);
        final label='bar $i time $time';
        broker.beginBar(i,b);
        final snap=broker.snapshot;
        eq(snap.size,p[8],label+' position_size');
        expect(snap.closedTrades.length,j(p[9]),reason:label+' closedtrades');
        final newClosed=snap.closedTrades.length>seen;
        if(newClosed){
          expect(snap.closedTrades.length,seen+1,reason:label);
          final t=snap.closedTrades.last,x=exits[requestBar]!,o=orders[requestBar]!;
          final mode=j(x[2]);
          expect(mode,j(o[2]),reason:label+' mode');
          expect(t.entryBar,j(x[4]),reason:label+' entry bar');
          expect(t.exitBar,j(x[5]),reason:label+' exit bar');
          eq(t.entryPrice,x[8],label+' entry price');
          eq(t.exitPrice,x[9],label+' exit price');
          eq(t.size,x[10],label+' quantity');
          eq(n(o[6]),x[6],label+' requested entry');
          eq(n(o[7]),x[7],label+' requested exit');
          final fill=snap.fills.last;
          if(fill.phase=='open'){gap++;}
          else if(fill.phase=='intrabar'){intrabar++;}
          else{fail(label+' unexpected fill phase '+fill.phase);}
          modeCounts[mode]++;seen++;
        }
        final issue=snap.size==0&&!newClosed;
        expect(issue,orders.containsKey(i),reason:label+' order issuance');
        if(issue){
          final mode=sequence++%12, o=orders[i]!;
          final isLong=mode<6,isStop=mode%6<3;
          final requested=b.close+(isLong==isStop?-1:1)*(10+[0.25,0.5,0.75][mode%3])*0.001;
          expect(mode,j(o[2]),reason:label+' order mode');
          expect(time,j(o[4]),reason:label+' order time');
          eq(0.001,o[5],label+' tick');eq(b.close,o[6],label+' request entry');
          eq(requested,o[7],label+' request exit');
          requestBar=i;
          broker.entry('E',isLong?PineBrokerDirection.long:PineBrokerDirection.short,1);
          broker.exit('X','E',isStop?requested:null,isStop?null:requested);
        }
        broker.endBar();
      }
      expect(sequence,399);expect(seen,398);
      expect(modeCounts,[34,34,33,33,33,33,33,33,33,33,33,33]);
      expect(gap,170);expect(intrabar,228);
      expect(requestBar,998);expect(broker.snapshot.closedTrades.length,398);
      expect(broker.snapshot.size,1);expect(broker.snapshot.pendingExit,'X');
      print('TLBROKER1_REAL '+jsonEncode({'bars':bars.length,'orders':sequence,'exits':seen,'modeCounts':modeCounts,'gap':gap,'intrabar':intrabar,'remainingRequest':requestBar,'tolerance':1e-9}));
    }finally{budget.stop();}
  });
  test('verified tier cannot silently activate for a different tick or next-open execution',(){
    for(final cfg in [
      const PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:1,processOnClose:true,verifiedFractionalExitCrossing:true),
      const PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:0.001,processOnClose:false,verifiedFractionalExitCrossing:true),
    ]){
      expect(cfg.validate,throwsA(isA<PineRuntimeException>()));
    }
  });
}
