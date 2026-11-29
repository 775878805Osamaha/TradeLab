import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_price_overlay.dart';
import 'package:tradelab_flutter/chart/pine_strategy_report_dialog.dart';
import 'package:tradelab_flutter/chart/pine_broker_emulator.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
void main(){
  test('actual general plot and label records index only revealed prefix',(){
    const src='''//@version=6
indicator("Actual overlay",overlay=true)
plot(close>open?close:na,"Entry",color=color.blue,style=plot.style_linebr)
plotshape(close>open,title="BUY",text="BUY",style=shape.labelup,location=location.belowbar,color=color.green,textcolor=color.white)''';
    final session=PineChartExecutionSession(source:src,context:PineExecutionContext());
    final bars=[const TradeCandle(1,3,0,2,timestampMs:0),const TradeCandle(2,3,0,1,timestampMs:60000),const TradeCandle(1,3,0,2,timestampMs:120000)];
    try{session.replacePrefix(bars,2);final result=session.snapshot();
      expect(result.overlay,isTrue);
      final data=PineOverlayData(result.display,2);
      expect(data.byBar[0]!.where((e)=>e.kind=='plotshape').single.args['text'],'BUY');
      expect(data.byBar[1]!.single.args['value'],isNull);
      expect(data.byBar[2],isNull);
      expect(()=>PineOverlayData(result.display,1),throwsArgumentError);
    }finally{session.close();}
  });
  testWidgets('strategy report uses actual emulator ledger and explicit points',(tester) async {
    final budget=PineRuntimeBudget();
    final b=PineBrokerEmulator(const PineBrokerConfig(initialCapital:10000,defaultQty:1,pointValue:1,minTick:0.1,processOnClose:true),budget);
    b.beginBar(0,const TradeCandle(10,11,9,10,timestampMs:0));
    b.entry('BUY',PineBrokerDirection.long,1);b.exit('EXIT','BUY',9,12);b.endBar();
    b.beginBar(1,const TradeCandle(10,12,10,12,timestampMs:60000));b.endBar();
    expect(b.snapshot.closedTrades.length,1);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:PineStrategyReportDialog(trades:b.snapshot.closedTrades,pointSize:0.5))));
    expect(find.text('صافي النقاط: 4.00'),findsOneWidget);
    expect(find.text('عامل الربح: ∞'),findsOneWidget);
    expect(find.text('BUY · BUY · 4.00 نقطة'),findsOneWidget);
    budget.stop();
  });
}
