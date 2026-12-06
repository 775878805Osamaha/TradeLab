import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_overlay_appearance.dart';
import 'package:tradelab_flutter/chart/chart_overlay_style_dialog.dart';
import 'package:tradelab_flutter/chart/chart_study_appearance.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_layout_library.dart';

void main(){
  test('overlay appearance preserves default legacy styles and template roundtrip',(){
    const defaults=ChartOverlayAppearance.standard;
    expect(defaults.color(ChartOverlayPlot.sma),0xFF2962FF);
    expect(defaults.width(ChartOverlayPlot.sma),1.6);
    expect(defaults.width(ChartOverlayPlot.bollingerBasis),1.25);
    expect(ChartIndicatorPreferences().encode(),isNot(contains('overlayAppearance')));
    final style=defaults.withPlot(ChartOverlayPlot.ema,
      const StudyPlotStyle(visible:false,color:0xFFEF5350,width:3)).withFill(true);
    expect(style.visible(ChartOverlayPlot.ema),isFalse);
    expect(style.color(ChartOverlayPlot.ema),0xFFEF5350);
    expect(style.width(ChartOverlayPlot.ema),3);
    final preset=ChartLayoutLibrary().put('overlay',ChartLayoutPreset(indicators:
      ChartIndicatorPreferences(overlayAppearance:style)));
    expect(ChartLayoutLibrary.decode(preset.encode()).items['overlay']!.indicators.overlayAppearance,style);
    expect(ChartOverlayAppearance.decode({'plots':{'unknown':{}},'bandFill':true}),isNull);
    expect(style.withPlot(ChartOverlayPlot.ema,const StudyPlotStyle()).withFill(false).isDefault,isTrue);
  });
  test('hidden plots cannot contribute values and band fill requires both bounds',(){
    final values=<double?>[1,2,3];
    final style=ChartOverlayAppearance.standard.withFill(true).withPlot(
      ChartOverlayPlot.bollingerLower,const StudyPlotStyle(visible:false));
    expect(style.visibleValues(ChartOverlayPlot.bollingerLower,values),isNull);
    expect(style.visibleValues(ChartOverlayPlot.bollingerUpper,values),same(values));
    expect(style.showBandFill,isFalse);
    expect(style.withPlot(ChartOverlayPlot.bollingerLower,const StudyPlotStyle()).showBandFill,isTrue);
    expect(overlayBandRuns([3,4,null,6,7,8],[1,2,3,4,5,6],0,5),[[0,1],[3,4]]);
    expect(overlayBandRuns([3,4,1,6,double.nan,8],[1,2,3,4,5,6],0,6),[[0,1]]);
    expect(overlayBandRuns([3,4,5],[1,2,3],0,1),isEmpty);
  });
  testWidgets('overlay dialog commits only explicit style draft',(tester)async{
    ChartOverlayAppearance? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(onPressed:()async{result=await showDialog<ChartOverlayAppearance>(context:context,
        builder:(_)=>const ChartOverlayStyleDialog(initial:ChartOverlayAppearance.standard));},
        child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay-visible-sma')));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('overlay-style-apply')));await tester.pumpAndSettle();
    expect(result?.visible(ChartOverlayPlot.sma),isFalse);
    expect(result?.visible(ChartOverlayPlot.ema),isTrue);
    expect(tester.takeException(),isNull);
  });
}
