import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_security_dispatch.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/chart/pine_strategy_metrics.dart';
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
    final rows=const LineSplitter().convert(File(fixture.file).readAsStringSync()).skip(1)
      .map((l)=>fixture.Row(l.substring(l.indexOf(',')+1).split('|'))).toList();
    final refRows=(capture['rows'] as List).cast<Map<String,dynamic>>();
    expect(refRows.map((r)=>r['time']).toList(),rows.map((r)=>r.open).toList(),
      reason:'Capture range must equal TLSEC1 timestamps including first bar');
    final byTime={for(final r in rows)r.open:r};
    final right=m['right_visible_bar_time'] as int;
    expect(byTime.containsKey(right),isTrue);
    final context=PineExecutionContext(ticker:m['ticker'] as String,tickerId:fixture.source,
      symbolType:m['symbol_type'] as String,minTick:(m['min_tick'] as num).toDouble(),
      timeframePeriod:'60',isStandard:true,rightVisibleBarTime:right,
      sessionCalendar:fixture.calendar(),
      exchangeOffsetsByOpenTime:{for(final r in rows)r.open:fixture.nyOffset(r.open)},
      overrides:Map<String,Object>.from(m['inputs'] as Map),
      externalLookup:(symbol,tf,stamp,through){
        final r=byTime[stamp];
        if(symbol!=fixture.external||tf!='60'||r==null||r.close!=through)return null;
        return PineExternalBar(r.ext);
      });
    final config=PineBrokerConfig(initialCapital:10000,defaultQty:(m['quantity'] as num).toDouble(),
      pointValue:(m['point_value'] as num).toDouble(),minTick:(m['min_tick'] as num).toDouble(),processOnClose:true);
    final source=File('test/fixtures/pine/ahv10.pine').readAsStringSync();
    final actual=[for(final r in rows)<String,Object?>{'time':r.open}];
    Map<String,Object?>? blocker;
    PineBrokerSnapshot? ledger;
    var complete=rows.length;
    for(final fields in groups){
      final audit=source+'\n'+fields.map((f)=>'plot('+expr(f)+', "__audit_$f")').join('\n')+'\n';
      final instance=PineV6LanguageProgram.compile(audit,preferGeneral:true,context:context,
        brokerConfig:config,enableDisplay:true).newInstance();
      var done=0;
      try{
        for(final r in rows){
          try{instance.advance(r.bar);done++;}
          on PineRuntimeException catch(e){
            final failure={'index':done,'time':r.open,'code':e.code,'message':e.message};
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
        if(done==rows.length){
          final snapshot=instance.brokerSnapshot!;
          if(ledger!=null)expect(snapshot.closedTrades,ledger.closedTrades,reason:'Audit changed ledger');
          ledger=snapshot;
        }
      }finally{instance.close();}
    }
    final dir=Directory(out)..createSync(recursive:true);
    void write(String name,Object data)=>File(dir.path+'/$name.json').writeAsStringSync(jsonEncode(data));
    write('ahv10_actual',{'kind':'AHV10_CAPTURE_V1','rows':actual.take(complete).toList(),'runtime_blocker':blocker});
    if(blocker!=null){fail('AHV10 runtime blocked; partial comparison input exported: $blocker');}
    final fullLedger=ledger!;
    final trades=fullLedger.closedTrades;
    write('trades_actual',{'kind':'trades','rows':[
      for(var i=0;i<trades.length;i++){'trade_number':i+1,'entry_time':rows[trades[i].entryBar].open,
        'exit_time':rows[trades[i].exitBar].open,'entry_price':trades[i].entryPrice,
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
