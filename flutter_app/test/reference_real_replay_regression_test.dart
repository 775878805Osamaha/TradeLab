import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/chart/reference_parity_lab.dart' as lab;
import 'pine_security_real_reference_test.dart' as fixture;

List<String> read(String path,String hash){
  final bytes=File(path).readAsBytesSync();
  expect(sha256.convert(bytes).toString(),hash);
  final lines=const LineSplitter().convert(utf8.decode(bytes));
  expect(lines.first,'Date,Message');
  return lines.skip(1).toList();
}
void compare(PineChartPreviewResult a,PineChartPreviewResult b,String label){
  expect(a.completedBars,b.completedBars,reason:label);
  expect(a.overlay,b.overlay,reason:label);
  expect(a.plots.map((p)=>p.title).toList(),b.plots.map((p)=>p.title).toList(),reason:label);
  for(var i=0;i<a.plots.length;i++){
    expect(a.plots[i].values,b.plots[i].values,reason:label+' plot '+a.plots[i].title);
  }
  // Internal deterministic reproduction ONLY. No TradingView ledger/count oracle.
  final x=a.broker!,y=b.broker!;
  expect([x.size,x.averagePrice,x.realizedProfit,x.equity,x.pendingEntry,x.pendingExit],
    [y.size,y.averagePrice,y.realizedProfit,y.equity,y.pendingEntry,y.pendingExit],reason:label);
  expect(x.closedTrades,y.closedTrades,reason:label+' internal trades');
  expect(x.fills,y.fills,reason:label+' internal fills');
  List<Object> events(PineChartPreviewResult r)=>r.display.events.map((e)=><Object?>[e.bar,e.kind,e.args]).toList();
  List<Object> tables(PineChartPreviewResult r)=>r.display.tables.map((t)=><Object?>[
    t.id,t.position,t.columns,t.rows,t.background,t.borderColor,t.borderWidth,t.cells]).toList();
  expect(events(a),events(b),reason:label+' plotshape/fill/bgcolor/alert/plot events');
  expect(tables(a),tables(b),reason:label+' table cells');
}
void main(){
  test('AHV10 real V2 replay: rewind, re-advance, full direct equivalence and failure isolation',(){
    final lines=read(lab.labV2,'6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f');
    expect(lines.length,5335);
    final bars=<TradeCandle>[];
    for(final line in lines.take(lab.labCount)){
      final split=line.indexOf(',"'),f=line.substring(split+2,line.length-1).split(',');
      expect(f.length,26);
      final t=int.parse(f[1]);
      expect(DateTime.parse(line.substring(0,split)).millisecondsSinceEpoch,t);
      bars.add(TradeCandle(double.parse(f[2]),double.parse(f[3]),double.parse(f[4]),double.parse(f[5]),
        timestampMs:t,volume:double.parse(f[6])));
    }
    final sec=read(lab.labSecurity,'87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32')
      .map((l)=>fixture.Row(l.substring(l.indexOf(',')+1).split('|'))).toList();
    final byTime={for(final r in sec)r.open:r};
    final bytes=File(lab.labSource).readAsBytesSync();
    expect(sha256.convert(bytes).toString(),'c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7');
    final original=utf8.decode(bytes);
    const anchor='// Entry + alert, then exit (stop moves every bar)';
    expect(original.split(anchor).length,2);
    final audit=original.replaceFirst(anchor,
      'plot(buy ? (sell ? 2 : 1) : (sell ? -1 : 0), "__replay_dir")\n'
      'plot(stopLevel, "__replay_stop")\nplot(targetLine, "__replay_target")\n'+anchor);
    var allowed=1000;
    var externalReads=0;
    // Keep viewport metadata fixed at an already-revealed candle (index 0);
    // otherwise the visible-window table intentionally changes across seeks.
    final ctx=PineExecutionContext(ticker:'GOLD',tickerId:fixture.source,symbolType:'cfd',
      minTick:.001,timeframePeriod:'60',isStandard:true,rightVisibleBarTime:bars.first.timestampMs!,
      sessionCalendar:fixture.calendar(),
      exchangeOffsetsByOpenTime:{for(final b in bars)b.timestampMs!:fixture.nyOffset(b.timestampMs!)},
      externalLookup:(symbol,tf,stamp,through){
        expect(stamp,lessThanOrEqualTo(bars[allowed-1].timestampMs!),
          reason:'External data cannot read unrevealed future');
        final r=byTime[stamp];
        if(symbol!=fixture.external||tf!='60'||r==null||r.close!=through)return null;
        expect(through,lessThanOrEqualTo(byTime[bars[allowed-1].timestampMs!]!.close));
        externalReads++;
        return PineExternalBar(r.ext);
      });
    PineChartExecutionSession make(bool experimental)=>PineChartExecutionSession(
      source:audit,context:ctx,
      brokerConfig:PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:.001,
        processOnClose:true,verifiedFractionalExitCrossing:experimental),
      limits:const PineRuntimeLimits(maxSteps:25000000,timeout:Duration(seconds:60)));
    final session=make(true),direct=make(true),strict=make(false);
    try{
      void rebuild(PineChartExecutionSession s,int n){
        allowed=n;s.replacePrefix(fixture.Poison(bars,n),n);
        expect(s.completedBars,n);
        expect(s.snapshot().display.events.every((e)=>e.bar<n),isTrue);
      }
      void append(PineChartExecutionSession s,int from,int to){
        for(var i=from;i<to;i++){allowed=i+1;s.advance(bars[i]);}
        expect(s.completedBars,to);
      }
      rebuild(session,1000);
      final first=session.snapshot();
      append(session,1000,3000);
      final middle=session.snapshot();
      rebuild(direct,3000);
      compare(middle,direct.snapshot(),'incremental 1000->3000 vs fresh');
      rebuild(session,1000);
      compare(first,session.snapshot(),'rewind 3000->1000');
      append(session,1000,3000);
      compare(middle,session.snapshot(),'re-advance 1000->3000');
      append(session,3000,lab.labCount);
      final full=session.snapshot();
      rebuild(direct,lab.labCount);
      compare(full,direct.snapshot(),'full incremental vs direct');
      expect(full.plots.singleWhere((p)=>p.title=='__replay_dir').values.length,lab.labCount);
      expect(externalReads,greaterThan(0));
      rebuild(strict,31);
      allowed=32;
      expect(()=>strict.advance(bars[31]),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','broker_exit_tick')));
      expect(strict.available,isFalse);
      expect(()=>strict.snapshot(),throwsA(isA<PineRuntimeException>().having((e)=>e.code,'code','chart_session_failed')));
      rebuild(strict,31);
      expect(strict.available,isTrue);
      print('AHV10_REAL_REPLAY '+jsonEncode({'bars':lab.labCount,'rewind':[1000,3000,1000,3000,lab.labCount],
        'plots':full.plots.length,'visualEvents':full.display.events.length,'tables':full.display.tables.length,
        'externalReads':externalReads,'internalReplayEquivalent':true,'strictFailedSnapshotBlocked':true,
        'nativeTradeParityVerified':false,'nativeVisualParityVerified':false}));
    }finally{session.close();direct.close();strict.close();}
  },timeout:const Timeout(Duration(minutes:4)));
}
