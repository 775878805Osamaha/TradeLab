import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_input_metadata.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_strategy_metrics.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
void main(){
  test('unchanged AHV10 exposes every input and Arabic group',(){
    final s=PineInputSpec.read(File('test/fixtures/pine/ahv10.pine').readAsStringSync());
    expect(s.length,87);
    expect(s.map((i)=>i.group).toSet().length,9);
    expect(s.first.group,'شروط الدخول');
    expect(s.first.variable,'wickTicks');
    expect(s.first.defaultValue,0);
    expect(s.firstWhere((i)=>i.variable=='reqStrong').options,[1,2]);
    expect(s.last.group,'العرض');
  });
  test('generic override uses actual runtime validator and execution',(){
    const script='''//@version=6
indicator("Input")
g = "الإعدادات"
n = input.int(2,"طول",minval=1,maxval=5,group=g)
plot(close*n)''';
    final spec=PineInputSpec.read(script).single;
    expect(spec.group,'الإعدادات');expect(()=>spec.validate(6),throwsException);
    final s=PineChartExecutionSession(source:script,context:PineExecutionContext(overrides:{spec.key:4}));
    try{s.replacePrefix([const TradeCandle(2,3,1,2,timestampMs:0)],1);expect(s.snapshot().plots.single.values,[8]);}finally{s.close();}
  });
  test('metrics derive from signed trade prices and explicit point units, not fabricated trades',(){
    PineBrokerTrade trade(double entry,double exit,double size)=>(entryId:'e',exitId:'x',entryBar:0,exitBar:1,entryPrice:entry,exitPrice:exit,size:size,profit:(exit-entry)*size);
    final m=PineStrategyMetrics.from([trade(10,12,1),trade(12,11,1),trade(12,13,-1),trade(10,10,1)],0.5);
    expect(m.netPoints,0);expect(m.wins,1);expect(m.losses,2);expect(m.breakeven,1);
    expect(m.profitFactor,1);expect(m.maxClosedDrawdown,4);expect(m.winRate,closeTo(100/3,1e-9));
  });
}
