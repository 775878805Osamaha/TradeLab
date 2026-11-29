import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_strategy_preview_settings.dart';
import 'package:tradelab_flutter/chart/pine_strategy_properties_dialog.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
const source='''//@version=6
strategy("Properties",overlay=true,pyramiding=0,process_orders_on_close=true,initial_capital=10000)
if bar_index == 0
    strategy.entry("BUY",strategy.long)
    strategy.exit("X","BUY",stop=9,limit=12)
plot(strategy.position_size)''';
const settings=PineStrategyPreviewSettings(capital:10000,qty:1,pointValue:1,minTick:0.1,pointSize:0.5,processOnClose:true);
const rows=[TradeCandle(10,11,9,10,timestampMs:0),TradeCandle(10,12,10,12,timestampMs:60000)];
void main(){
  test('explicit user settings reach worker, actual ledger; unsupported header still rejected',() async {
    expect(PineStrategyPreviewSettings.isStrategy(source),isTrue);
    final result=await previewClosedChartPine(source:source,ticker:'TEST',timeframe:'1',closedPrefix:rows,strategySettings:settings);
    expect(result.broker!.closedTrades.single.exitPrice,12);
    expect(result.completedBars,2);
    expect(()=>previewClosedChartPine(source:source,ticker:'TEST',timeframe:'1',closedPrefix:rows,strategySettings:const PineStrategyPreviewSettings(capital:0,qty:1,pointValue:1,minTick:0.1,pointSize:0.5,processOnClose:true)),throwsA(isA<PineRuntimeException>()));
    await expectLater(previewClosedChartPine(source:source.replaceAll('pyramiding=0','pyramiding=2'),ticker:'TEST',timeframe:'1',closedPrefix:rows,strategySettings:settings),throwsA(anything));
  });
  testWidgets('properties cannot execute without explicit consent and every value',(tester) async {
    await tester.binding.setSurfaceSize(const Size(500,1000));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    PineStrategyPreviewSettings? received;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(ctx)=>Scaffold(body:TextButton(
      onPressed:() async {received=await showDialog<PineStrategyPreviewSettings>(context:ctx,builder:(_)=>const PineStrategyPropertiesDialog());},child:const Text('Open'))))));
    await tester.tap(find.text('Open'));await tester.pumpAndSettle();
    final run=find.byKey(const Key('pine-properties-run'));
    expect(tester.widget<FilledButton>(run).onPressed,isNull);
    for(final p in {'capital':'10000','qty':'1','pointValue':'1','minTick':'0.1','pointSize':'0.5'}.entries){
      final field=find.byKey(Key('pine-property-'+p.key));await tester.ensureVisible(field);await tester.enterText(field,p.value);
    }
    FocusManager.instance.primaryFocus?.unfocus();await tester.pumpAndSettle();
    final confirm=find.byKey(const Key('pine-confirm-tier'));await tester.ensureVisible(confirm);await tester.tap(confirm);await tester.pumpAndSettle();
    await tester.tap(run);await tester.pumpAndSettle();
    expect(received!.pointSize,0.5);expect(received!.capital,10000);
  });
}
