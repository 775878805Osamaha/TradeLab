import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/chart/pine_strategy_metrics.dart';
import 'package:tradelab_flutter/chart/pine_session_calendar.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:crypto/crypto.dart';
import 'pine_security_real_reference_test.dart' as fixture;

// Explicit manual export, not a default green parity test. Only in-memory
// audit copies receive additional plots; no strategy or simulator file edits.
const groups=<List<String>>[
  ['haO','haH','haL'],['haC','trendDir','trendAge'],
  ['armed','zoneDir','zoneTop'],['zoneBottom','stopLevel','bullModel'],
  ['bearModel','setupBull','setupBear'],['buy','sell','curStop'],
  ['targetLine','position_size','closedtrades'],
];
const bools={'armed','bullModel','bearModel','setupBull','setupBear','buy','sell'};
const ints={'trendDir','trendAge','zoneDir','closedtrades'};
String expr(String field)=>switch(field){
  'position_size'=>'strategy.position_size','closedtrades'=>'strategy.closedtrades',
  _=>bools.contains(field)?'($field ? 1 : 0)':field,
};
Object? normalize(String field,double? value){
  if(bools.contains(field)){
    if(value!=0&&value!=1)throw StateError('Nonboolean audit value: $field $value');
    return value==1;
  }
  if(ints.contains(field)){
    if(value==null||value!=value.truncateToDouble())throw StateError('Noninteger audit value: $field $value');
    return value.toInt();
  }
  return value;
}

// Source candles come ONLY from the new capture; no legacy OHLCV fallback.
double captureNumber(Object? value,String field){
  if(value is! String&&value is! num)throw FormatException('Missing numeric '+field);
  final n=double.tryParse(value.toString());
  if(n==null||!n.isFinite)throw FormatException('Invalid numeric '+field);
  return n;
}
TradeCandle captureBar(Map<String,dynamic> row){
  final time=row['time'];
  if(time is! int||!row.containsKey('volume'))throw const FormatException('Missing exact time or volume field');
  final o=captureNumber(row['open'],'open'),h=captureNumber(row['high'],'high'),
    l=captureNumber(row['low'],'low'),c=captureNumber(row['close'],'close');
  final v=row['volume']==null?null:captureNumber(row['volume'],'volume');
  if(h<o||h<c||l>o||l>c||l>h||(v!=null&&v<0))throw const FormatException('Invalid OHLCV');
  return TradeCandle(o,h,l,c,timestampMs:time,volume:v);
}
List<TradeCandle> captureCandles(Map<String,dynamic> capture){
  if(capture['kind']!='AHV10_CAPTURE_V1'||capture['capture_format']!='ohlcv27'){
    throw const FormatException('Re-export AHV10 with 27-field OHLCV capture');
  }
  final rows=(capture['rows'] as List).cast<Map<String,dynamic>>();
  if(rows.isEmpty)throw const FormatException('Empty AHV10 capture');
  final bars=rows.map(captureBar).toList(growable:false);
  for(var i=1;i<bars.length;i++){
    if(bars[i].timestampMs!<=bars[i-1].timestampMs!)throw const FormatException('Unordered or duplicate capture time');
  }
  return bars;
}
typedef ContextRow=({int close,int offset,TradeCandle? external});
typedef ReferenceContext=({PineSessionCalendar calendar,Map<int,ContextRow> rows});
ReferenceContext loadReferenceContext(String? path){
  if(path==null){
    // Existing TLSEC1 supplies context only, never the primary candles.
    final bytes=File(fixture.file).readAsBytesSync();
    if(sha256.convert(bytes).toString()!='87238a9f361063cddc10b9274412418f817e69267f35b1fe21819180dbfa0c32'){
      throw const FormatException('TLSEC1 reference hash changed');
    }
    final rows=const LineSplitter().convert(utf8.decode(bytes)).skip(1)
      .map((l)=>fixture.Row(l.substring(l.indexOf(',')+1).split('|')));
    return (calendar:fixture.calendar(),rows:{
      for(final r in rows)r.open:(close:r.close,offset:fixture.nyOffset(r.open),external:r.ext)
    });
  }
  final data=jsonDecode(File(path).readAsStringSync()) as Map<String,dynamic>;
  final calendar=PineSessionCalendar(symbol:data['symbol'] as String,
    timezone:data['exchange_timezone'] as String,provenance:data['provenance'] as String,
    windows:[for(final w in data['session_windows'] as List)
      PineSessionWindow(w['open'] as int,w['close'] as int)]);
  if(data['external_symbol']!=fixture.external||data['timeframe']!='60'){
    throw const FormatException('External context symbol/timeframe mismatch');
  }
  final rows=<int,ContextRow>{};
  for(final r in (data['rows'] as List).cast<Map<String,dynamic>>()){
    final time=r['time'] as int,close=r['close_time'] as int,offset=r['offset_minutes'] as int;
    if(rows.containsKey(time)||!r.containsKey('external')||close<=time||offset.abs()>840){
      throw const FormatException('Invalid or duplicate external context row');
    }
    final ext=r['external']==null?null:captureBar(Map<String,dynamic>.from(r['external'] as Map));
    if(ext!=null&&ext.timestampMs!=time)throw const FormatException('External timestamp mismatch');
    rows[time]=(close:close,offset:offset,external:ext);
  }
  return (calendar:calendar,rows:rows);
}

void main(){
  test('Export actual AHV10 comparison inputs (explicit owner manifest required)',(){
    final env=Platform.environment;
    final manifestPath=env['AHV10_REFERENCE_MANIFEST'];
    final out=env['AHV10_ACTUAL_DIR'];
    final capturePath=env['AHV10_REFERENCE_JSON'];
    if(manifestPath==null||out==null||capturePath==null){
      throw StateError('Set AHV10_REFERENCE_MANIFEST, AHV10_ACTUAL_DIR, AHV10_REFERENCE_JSON; no parity pass without evidence');
    }
    final m=jsonDecode(File(manifestPath).readAsStringSync()) as Map<String,dynamic>;
    final capture=jsonDecode(File(capturePath).readAsStringSync()) as Map<String,dynamic>;
    expect(capture['kind'],'AHV10_CAPTURE_V1');
    expect(m['symbol'],fixture.source);expect(m['timeframe'],'60');
    expect(m['external_symbol'],fixture.external);
    expect(m['exchange_timezone'],'America/New_York');
    expect(m['initial_capital'],10000);
    expect(m['process_on_close'],true);
    expect(m['commission'],0);expect(m['slippage'],0);
    expect(m['pyramiding'],0);expect(m['bar_magnifier'],false);
    expect(m['calc_on_every_tick'],false);expect(m['calc_on_order_fills'],false);
    expect(m['backtest_fill_limits_assumption'],0);
    expect(m['quantity_type'],'fixed');
    final bars=captureCandles(capture);
    expect(m['history_complete'],true,reason:'Owner must confirm capture contains full calculation history');
    expect(m['first_bar_time'],bars.first.timestampMs,reason:'No silent warm-up trimming or seeding');
    final data=loadReferenceContext(env['AHV10_CONTEXT_JSON']);
    final cal=data.calendar;
    expect(cal.symbol,m['symbol']);expect(cal.timezone,m['exchange_timezone']);
    final right=m['right_visible_bar_time'] as int;
    final stamps=bars.map((bar)=>bar.timestampMs!).toSet();
    expect(stamps.contains(right),isTrue);
    final offsets=<int,int>{};
    for(var i=0;i<bars.length;i++){
      final stamp=bars[i].timestampMs!;
      final r=data.rows[stamp];
      if(r==null)throw StateError('Missing verified external/session coverage at $stamp; supply AHV10_CONTEXT_JSON');
      expect(cal.bucket(stamp,fixture.hour,fixture.hour).chartCloseMs,r.close);
      if(i>0)expect(cal.nextOpen(bars[i-1].timestampMs!,fixture.hour),stamp,
        reason:'Missing source candle inside verified calendar');
      offsets[stamp]=r.offset;
    }
    final context=PineExecutionContext(ticker:m['ticker'] as String,tickerId:fixture.source,
      symbolType:m['symbol_type'] as String,minTick:(m['min_tick'] as num).toDouble(),
      timeframePeriod:'60',isStandard:true,rightVisibleBarTime:right,
      sessionCalendar:cal,exchangeOffsetsByOpenTime:offsets,
      overrides:Map<String,Object>.from(m['inputs'] as Map),
      externalLookup:(symbol,tf,stamp,through){
        final r=data.rows[stamp];
        if(symbol!=fixture.external||tf!='60'||r==null||r.close!=through||!stamps.contains(stamp))return null;
        return PineExternalBar(r.external);
      });
    expect(m['verified_fractional_exit_crossing'],isA<bool>(),reason:'Explicit owner choice required; no silent broker opt-in');
    final config=PineBrokerConfig(initialCapital:10000,defaultQty:(m['quantity'] as num).toDouble(),
      pointValue:(m['point_value'] as num).toDouble(),minTick:(m['min_tick'] as num).toDouble(),processOnClose:true,
      verifiedFractionalExitCrossing:m['verified_fractional_exit_crossing'] as bool);
    final source=File('test/fixtures/pine/ahv10.pine').readAsStringSync();
    final actual=[for(final bar in bars)<String,Object?>{'time':bar.timestampMs,
      'open':bar.open,'high':bar.high,'low':bar.low,'close':bar.close,'volume':bar.volume}];
    Map<String,Object?>? blocker;
    PineBrokerSnapshot? ledger;
    var complete=bars.length;
    for(final fields in groups){
      final audit=source+'\n'+fields.map((f)=>'plot('+expr(f)+', "__audit_$f")').join('\n')+'\n';
      final instance=PineV6LanguageProgram.compile(audit,preferGeneral:true,context:context,
        brokerConfig:config,enableDisplay:true).newInstance(
          limits:const PineRuntimeLimits(maxSteps:25000000));
      var done=0;
      try{
        for(final bar in bars){
          try{instance.advance(bar);done++;}
          on PineRuntimeException catch(e){
            final failure={'index':done,'time':bar.timestampMs,'code':e.code,'message':e.message};
            if(blocker!=null)expect(failure,blocker,reason:'Audit changed failure');
            blocker=failure;break;
          }
        }
        if(fields!=groups.first)expect(done,complete,reason:'Audit changed coverage');
        complete=done;
        final outputs=instance.outputs;
        for(final f in fields){
          final series=outputs.singleWhere((p)=>p.title=='__audit_$f').values;
          for(var i=0;i<done;i++){actual[i][f]=normalize(f,series[i]);}
        }
        if(done==bars.length){
          final snapshot=instance.brokerSnapshot!;
          if(ledger!=null)expect(snapshot.closedTrades,ledger.closedTrades,reason:'Audit changed ledger');
          ledger=snapshot;
        }
      }finally{instance.close();}
    }
    final dir=Directory(out)..createSync(recursive:true);
    void write(String name,Object data)=>File(dir.path+'/$name.json').writeAsStringSync(jsonEncode(data));
    write('ahv10_actual',{'kind':'AHV10_CAPTURE_V1','capture_format':'ohlcv27','rows':actual.take(complete).toList(),'runtime_blocker':blocker});
    if(blocker!=null){fail('AHV10 runtime blocked; partial comparison input exported: $blocker');}
    final fullLedger=ledger!;
    final trades=fullLedger.closedTrades;
    write('trades_actual',{'kind':'trades','rows':[
      for(var i=0;i<trades.length;i++){'trade_number':i+1,'entry_time':bars[trades[i].entryBar].timestampMs,
        'exit_time':bars[trades[i].exitBar].timestampMs,'entry_price':trades[i].entryPrice,
        'exit_price':trades[i].exitPrice,'quantity':trades[i].size,'profit':trades[i].profit}
    ]});
    final metrics=PineStrategyMetrics.from(trades,(m['point_size'] as num).toDouble());
    final gp=trades.where((t)=>t.profit>0).fold<double>(0,(s,t)=>s+t.profit);
    final gl=trades.where((t)=>t.profit<0).fold<double>(0,(s,t)=>s-t.profit);
    write('stats_actual',{'kind':'stats','rows':[{
      'total_trades':trades.length,'wins':metrics.wins,'losses':metrics.losses,'breakeven':metrics.breakeven,
      'net_profit':fullLedger.realizedProfit,'gross_profit':gp,'gross_loss':gl,
      if(gl>0||gp==0)'profit_factor':gl>0?gp/gl:null,
      // Percent profitable counts breakeven trades in the denominator.
      'win_rate':trades.isEmpty?0:100*metrics.wins/trades.length,
      // Intrabar drawdown not exposed. Missing, never substitute points DD.
    }]});
  });
}
