import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'pine_security_real_reference_test.dart' as security;

const signalPath='test/fixtures/tradingview/pine-logs-AHV10.csv';
const signalHash='7f22e284d3aa7009bb81997ecccc769d36e0a1878ed0a06bd17a656739054428';
const v2Path='test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv';
const v2Hash='6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f';
const excludedFirst=1767326400000; // 2026-01-02 04:00 UTC; owner-authorized warm-up exception only.
const start=1767308400000; // 2026-01-01 23:00 UTC.
const stopTolerance=1e-3;
const targetTolerance=1e-9;

List<String> verifiedLines(String path,String hash){
  final bytes=File(path).readAsBytesSync();
  expect(sha256.convert(bytes).toString(),hash,reason:path);
  final lines=const LineSplitter().convert(utf8.decode(bytes));
  expect(lines.first,'Date,Message');
  return lines.skip(1).toList();
}
void main(){
  test('AHV10 owner signal acceptance: V2 raw OHLCV, default broker rejection, no trade-count comparison',(){
    final signals=<int,List<String>>{};
    var buyCount=0,sellCount=0;
    for(final line in verifiedLines(signalPath,signalHash)){
      final split=line.indexOf(',');
      final f=line.substring(split+1).split('|');
      expect(f.length,28);expect(f.first,'AHV10_CAPTURE_V1');
      final t=int.parse(f[1]);
      expect(DateTime.parse(line.substring(0,split)).millisecondsSinceEpoch,t);
      expect(signals.containsKey(t),isFalse);
      expect((f[22]=='true'&&f[23]=='false')||(f[22]=='false'&&f[23]=='true'),
        isTrue,reason:'Exactly one valid BUY or SELL flag at $t');
      if(f[22]=='true'){buyCount++;}else{sellCount++;}
      if(signals.isNotEmpty)expect(t,greaterThan(signals.keys.last));
      signals[t]=f;
    }
    expect(signals.length,219);expect(buyCount,137);expect(sellCount,82);
    final bars=<TradeCandle>[];
    final v2Lines=verifiedLines(v2Path,v2Hash);
    expect(v2Lines.length,5335);
    // Match existing V2 fixture policy: last row is not a confirmed calculation input.
    for(final line in v2Lines.take(v2Lines.length-1)){
      final split=line.indexOf(',"');
      expect(split,greaterThan(0));expect(line.endsWith('"'),isTrue);
      final f=line.substring(split+2,line.length-1).split(',');
      expect(f.length,26);expect(f[0],security.source);
      final t=int.parse(f[1]);
      expect(DateTime.parse(line.substring(0,split)).millisecondsSinceEpoch,t);
      if(bars.isNotEmpty)expect(t,greaterThan(bars.last.timestampMs!));
      bars.add(TradeCandle(double.parse(f[2]),double.parse(f[3]),double.parse(f[4]),
        double.parse(f[5]),timestampMs:t,volume:double.parse(f[6])));
    }
    expect(bars.length,5334);expect(bars.first.timestampMs,start);
    final byTime={for(final b in bars)b.timestampMs!:b};
    final reference={for(final e in signals.entries)
      if(e.key>=start&&e.key<=bars.last.timestampMs!)e.key:e.value};
    expect(reference.length,85);expect(reference.keys.first,excludedFirst);
    final end=reference.keys.last;
    // Oracle source check only: expected prices never feed the general engine.
    for(final e in reference.entries){
      final b=byTime[e.key];
      expect(b,isNotNull,reason:'Reference signal absent from V2: '+e.key.toString());
      expect([b!.open,b.high,b.low,b.close],
        e.value.sublist(2,6).map(double.parse).toList(),reason:'OHLC '+e.key.toString());
      final target=b.close+(e.value[22]=='true'?50:-50);
      expect(double.parse(e.value[25]),closeTo(target,targetTolerance),reason:'Reference target '+e.key.toString());
    }
    reference.remove(excludedFirst);
    expect(reference.length,84);
    final secRows=verifiedLines(security.file,'87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32')
      .map((line)=>security.Row(line.substring(line.indexOf(',')+1).split('|'))).toList();
    final secByTime={for(final r in secRows)r.open:r};
    final cal=security.calendar();
    for(var i=0;i<bars.length;i++){
      final t=bars[i].timestampMs!;
      final r=secByTime[t];
      expect(r,isNotNull,reason:'Missing verified external/session coverage '+t.toString());
      expect(cal.bucket(t,security.hour,security.hour).chartCloseMs,r!.close);
      if(i>0)expect(cal.nextOpen(bars[i-1].timestampMs!,security.hour),t);
    }
    final context=PineExecutionContext(ticker:'GOLD',tickerId:security.source,symbolType:'cfd',
      minTick:0.001,timeframePeriod:'60',isStandard:true,rightVisibleBarTime:bars.last.timestampMs!,
      sessionCalendar:cal,exchangeOffsetsByOpenTime:{for(final b in bars)b.timestampMs!:security.nyOffset(b.timestampMs!)},
      externalLookup:(symbol,tf,stamp,through){
        final r=secByTime[stamp];
        if(symbol!=security.external||tf!='60'||r==null||r.close!=through||!byTime.containsKey(stamp))return null;
        return PineExternalBar(r.ext);
      });
    final bytes=File('test/fixtures/pine/ahv10.pine').readAsBytesSync();
    expect(sha256.convert(bytes).toString(),'c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7');
    // Observe computed signals immediately BEFORE broker calls, including a
    // rejected order's bar. The original source bytes remain untouched.
    // A pre-broker observation is never a completed candle or fill.
    const anchor='// Entry + alert, then exit (stop moves every bar)';
    final original=utf8.decode(bytes);
    expect(original.split(anchor).length,2,reason:'Unique audited insertion point');
    const probes='plot(buy ? (sell ? 2 : 1) : (sell ? -1 : 0), "__signal_dir")\n'
      'plot(stopLevel, "__signal_stop")\nplot(targetLine, "__signal_target")\n';
    final audit=original.replaceFirst(anchor,probes+anchor);
    final program=PineV6LanguageProgram.compile(audit,preferGeneral:true,context:context,
      brokerConfig:const PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,
        minTick:0.001,processOnClose:true,verifiedFractionalExitCrossing:false),enableDisplay:true);
    // Finite audit-only budget already used by the combined capability gate.
    final instance=program.newInstance(limits:const PineRuntimeLimits(maxSteps:25000000));
    try{
      for(var i=0;i<bars.length;i++){
        try{instance.advance(bars[i]);}
        on PineRuntimeException catch(e){
          print('AHV10_SIGNAL_ACCEPTANCE_BLOCKER '+jsonEncode({
            'row':i,'candle':i+1,'time':bars[i].timestampMs,'completed':i,
            'code':e.code,'message':e.message,'fractionalOptIn':false}));
          // Diagnostic only. Compare the successfully returned prefix and, if
          // observed, the rejected candle's raw signal separately. Never
          // count a rejected candle as completed or mask the broker error.
          try {
            final outputs=instance.outputs;
            List<double?> series(String title)=>outputs.singleWhere((p)=>p.title==title).values;
            final dirs=series('__signal_dir'),stops=series('__signal_stop'),targets=series('__signal_target');
            final mismatches=<Map<String,Object?>>[];
            var prefixCompared=0,prefixExpectedSignals=0,prefixMatchedSignals=0;
            Map<String,Object?> observation(int j){
              final b=bars[j],t=b.timestampMs!,ref=reference[t];
              final expected=ref==null?0:ref[22]=='true'?1:-1;
              final actual=dirs[j],stop=stops[j],target=targets[j];
              final expectedStop=ref==null?null:double.parse(ref[17]);
              final expectedTarget=ref==null?null:b.close+expected*50;
              final stopError=stop==null||expectedStop==null?null:(stop-expectedStop).abs();
              final targetError=target==null||expectedTarget==null?null:(target-expectedTarget).abs();
              final matches=actual==expected&&(ref==null||
                (stopError!=null&&stopError<=stopTolerance&&targetError!=null&&targetError<=targetTolerance));
              return {'row':j,'time':t,'expectedDirection':expected,'actualDirection':actual,
                'expectedStop':expectedStop,'actualStop':stop,'stopAbsError':stopError,
                'expectedTarget':expectedTarget,'actualTarget':target,'targetAbsError':targetError,
                'matches':matches};
            }
            if(dirs.length<i||stops.length<i||targets.length<i){
              throw StateError('Missing committed prefix observations');
            }
            for(var j=0;j<i;j++){
              final t=bars[j].timestampMs!;
              if(t==excludedFirst||t>end)continue;
              final obs=observation(j);
              prefixCompared++;
              if(reference.containsKey(t)){
                prefixExpectedSignals++;
                if(obs['matches']==true)prefixMatchedSignals++;
              }
              if(obs['matches']!=true)mismatches.add(obs);
            }
            final rejected=dirs.length>i&&stops.length>i&&targets.length>i&&
                bars[i].timestampMs!=excludedFirst&&bars[i].timestampMs!<=end
                ?observation(i):null;
            print('AHV10_SIGNAL_PREFIX_DIAGNOSTIC '+jsonEncode({
              'completedCandles':i,'prefixCompared':prefixCompared,
              'prefixExpectedSignals':prefixExpectedSignals,'prefixMatchedSignals':prefixMatchedSignals,
              'prefixMismatches':mismatches,'rejectedCandleObservation':rejected,
              'rejectedCandleCompleted':false,'acceptancePassed':false}));
          }catch(diagnosticError){
            print('AHV10_SIGNAL_PREFIX_DIAGNOSTIC_ERROR '+diagnosticError.toString());
          }
          rethrow; // Required real failure, not a skipped or expected-error test.
        }
      }
      expect(instance.completedBars,bars.length);
      final outputs=instance.outputs;
      List<double?> series(String title)=>outputs.singleWhere((p)=>p.title==title).values;
      final directions=series('__signal_dir'),stops=series('__signal_stop'),targets=series('__signal_target');
      expect(directions.length,bars.length);expect(stops.length,bars.length);expect(targets.length,bars.length);
      var compared=0;
      for(var i=0;i<bars.length;i++){
        final b=bars[i],t=bars[i].timestampMs!;
        if(t==excludedFirst||t>end)continue;
        final e=reference[t];
        final dir=e==null?0:e[22]=='true'?1:-1;
        final label='time=$t (UTC '+DateTime.fromMillisecondsSinceEpoch(t,isUtc:true).toIso8601String()+')';
        expect(directions[i],dir,reason:'Signal direction or missing/extra signal '+label);
        if(e==null)continue;
        expect(stops[i],closeTo(double.parse(e[17]),stopTolerance),reason:'stopLevel '+label);
        expect(targets[i],closeTo(b.close+dir*50,targetTolerance),reason:'targetLine '+label);
        compared++;
      }
      expect(compared,84);
      print('AHV10_SIGNAL_ACCEPTANCE '+jsonEncode({'matched':compared,'excludedFirst':excludedFirst,
        'start':start,'end':end,'stopTolerance':stopTolerance,'scope':'signals only; not full candle/trade parity'}));
    }finally{instance.close();}
  });
}
