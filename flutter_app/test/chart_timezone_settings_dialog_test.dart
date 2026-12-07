import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_timezone_settings_dialog.dart';

void main(){
  test('one-anchor tools stay coherent when either endpoint is edited',(){
    for(final tool in ChartDrawingTool.values.where((t)=>t.oneAnchor)){
      const original=ChartAnchor(1,100),updated=ChartAnchor(3,120);
      final pattern=ChartPattern(tool:tool,start:original,end:original);
      for(final endpoint in [ChartAnchorEndpoint.start,ChartAnchorEndpoint.end]){
        final next=pattern.withEndpoint(endpoint,updated);
        expect(next.start,same(updated));expect(next.end,same(updated));
      }
    }
  });
  testWidgets('trend fib time dialog toggles baseline independently',(tester)async{
    ChartTimeZoneSettings? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(
      body:TextButton(onPressed:()async{
        result=await showDialog<ChartTimeZoneSettings>(context:context,
          builder:(_)=>const ChartTimeZoneSettingsDialog(initial:ChartTimeZoneSettings(),
            tool:ChartDrawingTool.trendFibTime));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final toggle=find.byKey(const Key('timezone-trend-line'));
    await tester.ensureVisible(toggle);await tester.tap(toggle);await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timezone-apply')));await tester.pumpAndSettle();
    expect(result?.showTrendLine,isFalse);
    expect(result?.levels,ChartTimeZoneSettings.trendDefaults);
    expect(tester.takeException(),isNull);
  });
  testWidgets('time zone settings validate levels and apply shaded interval settings',(tester)async{
    ChartTimeZoneSettings? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(
      body:TextButton(onPressed:()async{
        result=await showDialog<ChartTimeZoneSettings>(context:context,
          builder:(_)=>const ChartTimeZoneSettingsDialog(initial:ChartTimeZoneSettings()));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final input=find.byKey(const Key('timezone-levels'));
    final apply=find.byKey(const Key('timezone-apply'));
    await tester.enterText(input,'0,1,1');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(input,'-1,0,.5,233,377');await tester.pumpAndSettle();
    final fill=find.byKey(const Key('timezone-fill'));
    await tester.ensureVisible(fill);await tester.tap(fill);await tester.pumpAndSettle();
    final slider=find.byKey(const Key('timezone-opacity'));
    await tester.ensureVisible(slider);
    tester.widget<Slider>(slider).onChanged!(.35);
    await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(result?.levels,[-1,0,.5,233,377]);
    expect(result?.fill,isTrue);expect(result?.opacity,.35);
    expect(tester.takeException(),isNull);
  });
}
