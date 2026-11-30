import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

// No rounding; the existing emulator is the unit under test.
void main(){
  test('Export TLBROKER1 actual events using only captured OHLC and unmodified emulator',(){
    final path=Platform.environment['TLBROKER_REFERENCE_JSON'];
    final out=Platform.environment['TLBROKER_ACTUAL_JSON'];
    if(path==null||out==null)throw StateError('Explicit TLBROKER_REFERENCE_JSON and TLBROKER_ACTUAL_JSON required');
    final ref=jsonDecode(File(path).readAsStringSync()) as Map<String,dynamic>;
    expect(ref['kind'],'TLBROKER1');
    final records=ref['records'] as Map;
    final bars=(records['BAR'] as List).cast<Map>();
    final orders=(records['ORDER'] as List).cast<Map>();
    expect(bars.first['bar_index'],0,reason:'Full warm-up/position history required');
    double number(Object? v)=>double.parse(v.toString());
    final tick=number(orders.first['minTick']);
    expect(orders.every((o)=>number(o['minTick'])==tick),isTrue);
    // Point value 1 is a neutral test-only parameter: capture has no P&L,
    // and no profit or actual symbol point value is claimed here.
    final budget=PineRuntimeBudget();
    final broker=PineBrokerEmulator(PineBrokerConfig(initialCapital:1000000,defaultQty:1,
      pointValue:1,minTick:tick,processOnClose:true),budget);
    final actual=<String,List<Map<String,Object?>>>{'BAR':[],'ORDER':[],'EXIT':[]};
    int seen=0,sequence=0;
    Map<String,Object?>? lastOrder,blocker;
    try{
      for(final row in bars){
        final i=row['bar_index'] as int,t=row['time'] as int;
        final candle=TradeCandle(number(row['open']),number(row['high']),number(row['low']),
          number(row['close']),timestampMs:t);
        try{
          broker.beginBar(i,candle);
          final before=broker.snapshot;
          final newClosed=before.closedTrades.length>seen;
          if(newClosed){
            final trade=before.closedTrades.last,order=lastOrder!;
            actual['EXIT']!.add({'mode':order['mode'],'requestBar':order['requestBar'],
              'entryBar':trade.entryBar,'exitBar':trade.exitBar,'requestedEntry':order['requestedEntry'],
              'requested':order['requested'],'entryPrice':trade.entryPrice,
              'exitPrice':trade.exitPrice,'size':trade.size});
            seen=before.closedTrades.length;
          }
          if(before.size==0&&!newClosed){
            final mode=sequence++%12,isLong=mode<6,isStop=mode%6<3;
            final distance=(10+[0.25,0.5,0.75][mode%3])*tick;
            final request=candle.close+(isLong==isStop?-distance:distance);
            lastOrder={'mode':mode,'requestBar':i,'time':t,'minTick':tick,
              'requestedEntry':candle.close,'requested':request};
            actual['ORDER']!.add(lastOrder);
            broker.entry('E',isLong?PineBrokerDirection.long:PineBrokerDirection.short,1);
            broker.exit('X','E',isStop?request:null,isStop?null:request);
          }
          actual['BAR']!.add({'bar_index':i,'time':t,'open':candle.open,'high':candle.high,
            'low':candle.low,'close':candle.close,'position_size':before.size,'closedtrades':before.closedTrades.length});
          broker.endBar();
        }on PineRuntimeException catch(e){
          blocker={'index':i,'time':t,'code':e.code,'message':e.message};break;
        }
      }
    }finally{budget.stop();}
    File(out).writeAsStringSync(jsonEncode({'kind':'TLBROKER1','records':actual,'runtime_blocker':blocker}));
    if(blocker!=null)fail('Broker stopped; unrounded actual events exported: $blocker');
  });
}
