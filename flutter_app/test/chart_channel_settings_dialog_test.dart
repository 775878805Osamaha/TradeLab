import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_channel_settings_dialog.dart';

void main(){
  test('channel fill is validated and round trips independently from line style',(){
    final settings=ChartChannelSettings.parse('0,.5,1',left:true,right:false,fill:true,
      fillColor:0xFF26A69A,fillOpacity:.35)!;
    expect(ChartChannelSettings.decode(settings.encode()).encode(),settings.encode());
    expect(ChartChannelSettings.parse('0,1',left:false,right:true,fill:true,fillOpacity:double.nan),isNull);
    expect(()=>ChartChannelSettings.decode({...settings.encode(),'fillOpacity':2}),throwsFormatException);
    expect(()=>ChartChannelSettings.decode({...settings.encode(),'fillColor':-1}),throwsFormatException);
    expect(ChartChannelSettings.decode(const ChartChannelSettings().encode()).isDefault,isTrue);
  });
  testWidgets('channel dialog validates and saves ratios, extension, color and opacity',(tester)async{
    ChartChannelSettings? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(
      body:TextButton(onPressed:()async{
        result=await showDialog<ChartChannelSettings>(context:context,
          builder:(_)=>const ChartChannelSettingsDialog(pattern:ChartPattern(
            tool:ChartDrawingTool.parallelChannel,start:ChartAnchor(1,100),
            end:ChartAnchor(5,120),offsetAnchor:ChartAnchor(6,110))));
      },child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final input=find.byKey(const Key('channel-levels'));
    final apply=find.byKey(const Key('channel-apply'));
    await tester.enterText(input,'0,1,1');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed,isNull);
    await tester.enterText(input,'0,.5,1');await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channel-left')));await tester.pumpAndSettle();
    final fill=find.byKey(const Key('channel-fill'));
    await tester.ensureVisible(fill);await tester.tap(fill);await tester.pumpAndSettle();
    // Use the actual ARGB integer for teal.
    final teal=find.byKey(Key('channel-fill-color-${0xFF26A69A}'));
    await tester.ensureVisible(teal);await tester.tap(teal);await tester.pumpAndSettle();
    final slider=find.byKey(const Key('channel-fill-opacity'));
    await tester.ensureVisible(slider);await tester.pumpAndSettle();
    tester.widget<Slider>(slider).onChanged!(.35);
    await tester.pumpAndSettle();
    await tester.tap(apply);await tester.pumpAndSettle();
    expect(result?.levels,[0,.5,1]);expect(result?.extendLeft,isTrue);
    expect(result?.fill,isTrue);expect(result?.fillColor,0xFF26A69A);
    expect(result?.fillOpacity,.35);
    expect(tester.takeException(),isNull);
  });
}
