import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'pine_broker_emulator.dart';
import 'pine_execution_context.dart';
import 'pine_runtime_core.dart';
import 'pine_security_dispatch.dart';
import 'pine_session_calendar.dart';
import 'pine_v6_language_runtime.dart';
import '../data/tradelab_data.dart';

const labV2='test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv';
const labSecurity='test/fixtures/tradingview/pine-logs-TradeLab Security Reference Capture V1.csv';
const labSignals='test/fixtures/tradingview/pine-logs-AHV10.csv';
const labSource='test/fixtures/pine/ahv10.pine';
const labCount=5334;
const labWarmup=1767326400000;
const hour=3600000;
const source='TVC:GOLD';
const external='OANDA:XAGUSD';

// The recorded 2026 reference calendar only, never live broker metadata.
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

class LabInput {
  const LabInput(this.v2,this.security,this.signals,this.pine,this.cutoff,this.experimental);
  final String v2,security,signals,pine;
  final int cutoff;
  final bool experimental;
}
class LabDifference {
  const LabDifference(this.time,this.expected,this.actual,this.stopError,this.targetError);
  final int time,expected;
  final double? actual,stopError,targetError;
}
class LabResult {
  const LabResult({required this.bars,required this.directions,required this.stops,
    required this.targets,required this.trades,required this.expected,required this.matched,
    required this.differences,required this.completed,required this.experimental,
    required this.blocker,required this.steps});
  final List<TradeCandle> bars;
  final List<double?> directions,stops,targets;
  final List<PineBrokerTrade> trades;
  final int expected,matched,completed,steps;
  final bool experimental;
  final List<LabDifference> differences;
  final String? blocker;
}
List<String> _lines(String raw,String hash){
  if(sha256.convert(utf8.encode(raw)).toString()!=hash)throw const FormatException('Reference SHA-256 mismatch');
  final l=const LineSplitter().convert(raw);
  if(l.first!='Date,Message')throw const FormatException('Invalid reference header');
  return l.skip(1).toList();
}
void _require(bool ok,String message){if(!ok)throw FormatException(message);}
LabResult runReferenceLab(LabInput input){
  _require(input.cutoff>=1&&input.cutoff<=labCount,'Invalid cutoff');
  final v2=_lines(input.v2,'6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f');
  _require(v2.length==5335,'V2 count');
  final bars=<TradeCandle>[];
  for(final line in v2.take(input.cutoff)){
    final split=line.indexOf(',"');
    _require(split>0&&line.endsWith('"'),'V2 shape');
    final f=line.substring(split+2,line.length-1).split(',');
    _require(f.length==26&&f[0]==source,'V2 symbol/schema');
    final t=int.parse(f[1]);
    _require(DateTime.parse(line.substring(0,split)).millisecondsSinceEpoch==t,'V2 time');
    bars.add(TradeCandle(double.parse(f[2]),double.parse(f[3]),double.parse(f[4]),double.parse(f[5]),
      timestampMs:t,volume:double.parse(f[6])));
  }
  _require(bars.first.timestampMs==1767308400000,'V2 start');
  final sec=<int,({int close,TradeCandle? bar})>{};
  for(final line in _lines(input.security,'87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32')){
    final f=line.substring(line.indexOf(',')+1).split('|');
    _require(f.length==38&&f[0]=='TLSEC1'&&f[1]==source&&f[6]==external,'TLSEC1 schema');
    final t=int.parse(f[8]);
    if(t>bars.last.timestampMs!)continue;
    final ext=f[30]=='NaN'?null:TradeCandle(double.parse(f[31]),double.parse(f[32]),double.parse(f[33]),double.parse(f[34]),
      timestampMs:int.parse(f[30]),volume:f[35]=='NaN'?null:double.parse(f[35]));
    sec[t]=(close:int.parse(f[9]),bar:ext);
  }
  final cal=calendar();
  for(var i=0;i<bars.length;i++){
    final t=bars[i].timestampMs!;
    _require(sec.containsKey(t)&&cal.bucket(t,hour,hour).chartCloseMs==sec[t]!.close,'Session coverage');
    if(i>0)_require(cal.nextOpen(bars[i-1].timestampMs!,hour)==t,'Non-contiguous historical input');
  }
  final refs=<int,({int direction,double stop,double target})>{};
  int lastReferenceTime=0;
  for(final line in _lines(input.signals,'7f22e284d3aa7009bb81997ecccc769d36e0a1878ed0a06bd17a656739054428')){
    final f=line.substring(line.indexOf(',')+1).split('|');
    _require(f.length==28&&f[0]=='AHV10_CAPTURE_V1','Signal schema');
    final t=int.parse(f[1]);
    lastReferenceTime=t;
    if(t<bars.first.timestampMs!||t==labWarmup||t>bars.last.timestampMs!)continue;
    _require((f[22]=='true'&&f[23]=='false')||(f[22]=='false'&&f[23]=='true'),'Signal flag');
    refs[t]=(direction:f[22]=='true'?1:-1,stop:double.parse(f[17]),target:double.parse(f[25]));
  }
  _require(sha256.convert(utf8.encode(input.pine)).toString()=='c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7','Pine source fingerprint');
  const anchor='// Entry + alert, then exit (stop moves every bar)';
  _require(input.pine.split(anchor).length==2,'Audit insertion');
  final audit=input.pine.replaceFirst(anchor,
    'plot(buy ? (sell ? 2 : 1) : (sell ? -1 : 0), "__lab_dir")\n'
    'plot(stopLevel, "__lab_stop")\nplot(targetLine, "__lab_target")\n'+anchor);
  final ctx=PineExecutionContext(ticker:'GOLD',tickerId:source,symbolType:'cfd',minTick:.001,
    timeframePeriod:'60',isStandard:true,rightVisibleBarTime:bars.last.timestampMs!,
    sessionCalendar:cal,exchangeOffsetsByOpenTime:{for(final b in bars)b.timestampMs!:nyOffset(b.timestampMs!)},
    externalLookup:(symbol,tf,stamp,through){
      final r=sec[stamp];
      if(symbol!=external||tf!='60'||r==null||r.close!=through||stamp>bars.last.timestampMs!)return null;
      return PineExternalBar(r.bar);
    });
  final program=PineV6LanguageProgram.compile(audit,preferGeneral:true,context:ctx,
    brokerConfig:PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:.001,
      processOnClose:true,verifiedFractionalExitCrossing:input.experimental),enableDisplay:true);
  final instance=program.newInstance(limits:const PineRuntimeLimits(maxSteps:25000000,timeout:Duration(seconds:60)));
  var completed=0;
  String? blocker;
  try{
    for(final b in bars){
      try{instance.advance(b);completed++;}
      on PineRuntimeException catch(e){blocker=e.code+': '+e.message;break;}
    }
    final outputs=instance.outputs;
    List<double?> series(String name)=>outputs.singleWhere((p)=>p.title==name).values.take(completed).toList();
    final dirs=series('__lab_dir'),stops=series('__lab_stop'),targets=series('__lab_target');
    _require(dirs.length==completed&&stops.length==completed&&targets.length==completed,'Incomplete output prefix');
    final diffs=<LabDifference>[];
    var expected=0,matched=0;
    for(var i=0;i<completed;i++){
      final b=bars[i],t=b.timestampMs!;
      if(t==labWarmup||t>lastReferenceTime)continue;
      final ref=refs[t],dir=ref?.direction??0;
      final se=ref==null||stops[i]==null?null:(stops[i]!-ref.stop).abs();
      final te=ref==null||targets[i]==null?null:(targets[i]!-ref.target).abs();
      final ok=dirs[i]==dir&&(ref==null||(se!=null&&se<=.001&&te!=null&&te<=1e-9));
      if(ref!=null){expected++;if(ok)matched++;}
      if(!ok)diffs.add(LabDifference(t,dir,dirs[i],se,te));
    }
    // Never publish partial ledger mutations after a rejection.
    final trades=blocker==null?instance.brokerSnapshot!.closedTrades:<PineBrokerTrade>[];
    return LabResult(bars:bars.take(completed).toList(),directions:dirs,stops:stops,targets:targets,
      trades:trades,expected:expected,matched:matched,differences:diffs,completed:completed,
      experimental:input.experimental,blocker:blocker,steps:instance.budget.steps);
  }finally{instance.close();}
}
