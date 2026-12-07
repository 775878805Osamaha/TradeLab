import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_overlay_appearance.dart';
import 'package:tradelab_flutter/chart/chart_overlay_legend.dart';
import 'package:tradelab_flutter/chart/chart_study_appearance.dart';

void main(){
  test('legend uses only revealed selected values and respects hidden plots',(){
    final series=<ChartOverlaySeries>[
      (plot:ChartOverlayPlot.sma,label:'SMA 12',values:[null,100,101,102]),
      (plot:ChartOverlayPlot.ema,label:'EMA 14',values:[99,100,double.nan,103]),
    ];
    final style=ChartOverlayAppearance.standard.withPlot(ChartOverlayPlot.sma,
      const StudyPlotStyle(visible:false));
    expect(overlayLegendEntries(series,style,index:1,revealedCount:2).single.value,100);
    expect(overlayLegendEntries(series,style,index:3,revealedCount:2).single.value,isNull);
    expect(overlayLegendEntries(series,style,index:null,revealedCount:4).single.value,isNull);
    expect(overlayLegendEntries(series,style,index:2,revealedCount:4).single.value,isNull);
    expect(overlayLegendEntries(series,ChartOverlayAppearance.standard,index:0,revealedCount:4).first.value,isNull);
  });
  testWidgets('legend stays compact at 320px and opens appearance settings',(tester)async{
    await tester.binding.setSurfaceSize(const Size(320,600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    var opened=false;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Align(alignment:Alignment.topCenter,
      child:ChartOverlayLegend(entries:[
        for(final plot in ChartOverlayPlot.values)
          (plot:plot,label:plot.label,value:plot==ChartOverlayPlot.ema?null:35000.25,color:plot.nativeColor),
      ],background:Colors.white,foreground:Colors.black,format:(v)=>v.toStringAsFixed(2),
        onSettings:()=>opened=true)))));
    expect(find.text('EMA  —'),findsOneWidget);
    expect(find.text('SMA  35000.25'),findsOneWidget);
    expect(tester.getSize(find.byType(ChartOverlayLegend)).height,lessThanOrEqualTo(36));
    await tester.drag(find.byKey(const Key('chart-overlay-legend-scroll')),const Offset(-500,0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-overlay-legend-settings')));
    expect(opened,isTrue);expect(tester.takeException(),isNull);
  });
}
