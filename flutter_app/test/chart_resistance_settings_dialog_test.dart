import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_resistance_settings_dialog.dart';

void main(){
  Future<void> open(WidgetTester tester,ChartDrawingTool tool,
    ValueChanged<ChartResistanceSettings?> onResult)async{
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(
      body:TextButton(onPressed:()async{
        onResult(await showDialog<ChartResistanceSettings>(context:context,
          builder:(_)=>ChartResistanceSettingsDialog(pattern:ChartPattern(
            tool:tool,start:const ChartAnchor(1,100),end:const ChartAnchor(5,120)))));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
  }
  testWidgets('fan price and time ratios are independently editable and validated',(tester)async{
    ChartResistanceSettings? result;
    await open(tester,ChartDrawingTool.fibResistanceFan,(v)=>result=v);
    final price=find.byKey(const Key('resistance-levels'));
    final time=find.byKey(const Key('resistance-time-levels'));
    final apply=find.byKey(const Key('resistance-apply'));
    await tester.enterText(price,'0.5,0.5');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(price,'0.382,1');await tester.pumpAndSettle();
    await tester.enterText(time,'0.33,0.66');await tester.pumpAndSettle();
    final reverse=find.byKey(const Key('resistance-reverse'));
    await tester.ensureVisible(reverse);await tester.tap(reverse);await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(result?.levels,[.382,1]);expect(result?.timeLevels,[.33,.66]);
    expect(result?.reverse,isTrue);expect(tester.takeException(),isNull);
  });
  testWidgets('circle settings expose levels without redundant full-circle control',(tester)async{
    ChartResistanceSettings? result;
    await open(tester,ChartDrawingTool.fibCircles,(v)=>result=v);
    expect(find.byKey(const Key('resistance-circle')),findsNothing);
    expect(find.byKey(const Key('resistance-time-levels')),findsNothing);
    await tester.enterText(find.byKey(const Key('resistance-levels')),'0.236,0.618,1');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('resistance-apply')));await tester.pumpAndSettle();
    expect(result?.levels,[.236,.618,1]);
    expect(tester.takeException(),isNull);
  });
  testWidgets('arc settings expose full circle without time-ratio field',(tester)async{
    ChartResistanceSettings? result;
    await open(tester,ChartDrawingTool.fibResistanceArcs,(v)=>result=v);
    expect(find.byKey(const Key('resistance-time-levels')),findsNothing);
    final circle=find.byKey(const Key('resistance-circle'));
    await tester.ensureVisible(circle);await tester.tap(circle);await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('resistance-apply')));await tester.pumpAndSettle();
    expect(result?.fullCircle,isTrue);expect(tester.takeException(),isNull);
  });
}
