import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_pitchfork_settings_dialog.dart';

void main(){
  test('variant switch preserves all anchors and custom appearance',(){
    const p=ChartPattern(tool:ChartDrawingTool.pitchfork,
      start:ChartAnchor(1,100),end:ChartAnchor(5,120),
      offsetAnchor:ChartAnchor(8,110),colorValue:0xFF123456,strokeWidth:2.5,
      pitchforkSettings:ChartPitchforkSettings(levels:[0,.5,-1],extendLeft:true));
    for(final tool in [ChartDrawingTool.pitchfork,ChartDrawingTool.schiffPitchfork,
      ChartDrawingTool.modifiedSchiffPitchfork]){
      final next=p.withPitchforkTool(tool)!;
      expect(next.tool,tool);
      expect(next.start,same(p.start));expect(next.end,same(p.end));
      expect(next.offsetAnchor,same(p.offsetAnchor));
      expect(next.pitchforkSettings,same(p.pitchforkSettings));
      expect(next.colorValue,p.colorValue);expect(next.strokeWidth,p.strokeWidth);
    }
    expect(p.withPitchforkTool(ChartDrawingTool.trendLine),isNull);
  });
  testWidgets('settings validates duplicate levels and applies extension draft',(tester)async{
    ChartPitchforkSettings? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(
      body:TextButton(onPressed:()async{
        result=await showDialog<ChartPitchforkSettings>(context:context,
          builder:(_)=>const ChartPitchforkSettingsDialog(initial:ChartPitchforkSettings()));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final input=find.byKey(const Key('pitchfork-levels'));
    final apply=find.byKey(const Key('pitchfork-apply'));
    await tester.enterText(input,'0, 1, 1');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(input,'0, .5, -1.5');await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pitchfork-left')));await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(result?.levels,[0,.5,-1.5]);expect(result?.extendLeft,isTrue);
    expect(tester.takeException(),isNull);
  });
}
