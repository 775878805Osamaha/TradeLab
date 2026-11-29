import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_v6_language_runtime.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'pine_ahv10_reference_export_manual.dart' as audit;

void main(){
  test('reference audit covers exactly 21 distinct non-time fields',(){
    final fields=audit.groups.expand((g)=>g).toList();
    expect(fields.length,21);expect(fields.toSet().length,21);
    expect(audit.groups.every((g)=>g.length<=3),isTrue);
    expect(audit.normalize('armed',1),true);
    expect(audit.normalize('armed',0),false);
    expect(()=>audit.normalize('armed',null),throwsStateError);
    expect(audit.normalize('trendDir',-1),-1);
    expect(audit.normalize('trendDir',1),isA<int>());
    expect(()=>audit.normalize('trendDir',0.5),throwsStateError);
    expect(audit.normalize('haO',null),isNull);
  });
  test('synthetic appended observation plots do not change existing plots or broker ledger',(){
    const source='''//@version=6
strategy("Audit smoke", pyramiding=0, process_orders_on_close=true, initial_capital=10000)
armed = close > open
trendDir = armed ? 1 : -1
if bar_index == 0
    strategy.entry("L",strategy.long)
    strategy.exit("X","L",stop=95,limit=105)
plot(close)''';
    final bars=[const TradeCandle(99,101,98,100,timestampMs:0),
      const TradeCandle(101,106,100,104,timestampMs:60000)];
    final fields=['armed','trendDir','position_size'];
    final appended=source+'\n'+fields.map((f)=>'plot('+audit.expr(f)+', "__audit_$f")').join('\n');
    PineV6LanguageProgram compile(String s)=>PineV6LanguageProgram.compile(s,
      preferGeneral:true,context:PineExecutionContext(),enableDisplay:true,
      brokerConfig:const PineBrokerConfig(initialCapital:10000,defaultQty:1,
        pointValue:1,minTick:1,processOnClose:true));
    final plain=compile(source).newInstance(),observed=compile(appended).newInstance();
    try{
      for(final b in bars){plain.advance(b);observed.advance(b);}
      expect(observed.outputs.first.values,plain.outputs.first.values);
      expect(observed.brokerSnapshot!.closedTrades,plain.brokerSnapshot!.closedTrades);
      expect(observed.brokerSnapshot!.fills,plain.brokerSnapshot!.fills);
      expect(observed.outputs.singleWhere((p)=>p.title=='__audit_armed').values,[1,1]);
      expect(observed.outputs.singleWhere((p)=>p.title=='__audit_trendDir').values,[1,1]);
      expect(observed.outputs.singleWhere((p)=>p.title=='__audit_position_size').values,[0,0]);
    }finally{plain.close();observed.close();}
  });
}
