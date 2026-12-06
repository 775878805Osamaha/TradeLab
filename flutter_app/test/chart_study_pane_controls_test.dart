import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_appearance.dart';
import 'package:tradelab_flutter/chart/chart_study_guides.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:tradelab_flutter/chart/chart_source_time_grid.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';

void main() {
  test('thresholds survive reduced tick density, exclude offscreen levels', () {
    expect(ChartStudyGuides.band(ChartStudy.rsi),(30.0,70.0));
    expect(ChartStudyGuides.ticks(ChartStudy.rsi,0,100,40,24).take(2),[30,70]);
    expect(ChartStudyGuides.ticks(ChartStudy.rsi,40,60,80,12),isNot(contains(30)));
    expect(ChartStudyGuides.ticks(ChartStudy.macd,-2,2,80,12).first,0);
  });
  test('disabling guides restores ordinary axis ticks without forcing thresholds',(){
    final hidden=ChartStudyGuides.ticks(ChartStudy.rsi,0,100,40,24,includeGuides:false);
    expect(hidden,isNot(contains(30)));
    expect(hidden,isNot(contains(70)));
    expect(ChartStudyGuides.ticks(ChartStudy.rsi,0,100,40,24),containsAll([30,70]));
  });
  test('study domain memo reuses the exact visible range and invalidates new data',(){
    final memo=ChartStudyDomainMemo();
    final lines=[ChartStudyLine('ATR',List<double>.generate(100,(i)=>i+1.0),0xFF123456)];
    const viewport=ChartViewport(barWidth:10,scrollBars:10,rightMarginBars:0);
    final a=memo.valuesFor(ChartStudy.atr,lines,viewport,300,100);
    expect(memo.valuesFor(ChartStudy.atr,lines,viewport,300,100),same(a));
    expect(memo.calculations,1);
    final shifted=viewport.pan(deltaX:50,plotWidth:300,candleCount:100);
    final b=memo.valuesFor(ChartStudy.atr,lines,shifted,300,100);
    expect(b.maximum,isNot(a.maximum));
    expect(memo.calculations,2);
    final changed=[ChartStudyLine('ATR',List<double>.filled(100,250),0xFF123456)];
    final c=memo.valuesFor(ChartStudy.atr,changed,shifted,300,100);
    expect(c.minimum,greaterThan(249));
    expect(memo.calculations,3);
    final reset=memo.valuesFor(ChartStudy.rsi,changed,shifted,300,100);
    expect(reset.maximum,100);
    expect(memo.calculations,4);
  });
  test('hidden plots cannot distort automatic scale of visible plots',(){
    final lines=[ChartStudyLine('MACD',[1,2,3],0xFF2962FF),
      ChartStudyLine('Signal',[1000,2000,3000],0xFFFF9800)];
    final appearance=StudyAppearance.standard.withPlot('Signal',
      const StudyPlotStyle(visible:false));
    const viewport=ChartViewport(barWidth:10,scrollBars:0,rightMarginBars:0);
    final domain=ChartStudyDomain.visible(ChartStudy.macd,
      lines.where((l)=>appearance.visible(l.name)).toList(),viewport,300,3);
    expect(domain.maximum,lessThan(4));
    expect(lines.last.values,[1000,2000,3000]);
  });
  test('anchored study zoom preserves the original value under the finger',(){
    const auto=ChartStudyDomain(-100,100);
    for(final fraction in [0.0,.2,.5,.8,1.0]){
      var transform=ChartStudyScaleTransform.automatic;
      final expected=100-200*fraction;
      for(final delta in [-20.0,-50.0,10.0,400.0,-400.0]){
        transform=transform.drag(delta,fraction);
        final domain=transform.apply(auto);
        expect(domain.maximum-(domain.maximum-domain.minimum)*fraction,closeTo(expected,1e-9));
        expect(transform.factor,inInclusiveRange(.1,10));
      }
      expect(transform.drag(double.nan,fraction),same(transform));
    }
    expect(ChartStudyScaleTransform.automatic.apply(auto),same(auto));
  });
  testWidgets('study axis retains first touch and full vertical drag distance',(tester)async{
    final updates=<(double,double)>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(child:SizedBox(
      width:320,height:130,child:ChartStudyPane(study:ChartStudy.rsi,
      lines:[ChartStudyLine('RSI',[30,50,70],0xFF7E57C2)],
      viewport:const ChartViewport(barWidth:10,scrollBars:0,rightMarginBars:0),
      candleCount:3,onAxisZoom:(dy,anchor)=>updates.add((dy,anchor))))))));
    final rect=tester.getRect(find.byKey(const Key('study-axis-rsi')));
    final finger=await tester.startGesture(rect.topLeft+const Offset(30,50));
    await finger.moveBy(const Offset(0,-25));
    await finger.moveBy(const Offset(0,-10));
    await finger.up();await tester.pumpAndSettle();
    expect(updates,isNotEmpty);
    expect(updates.fold<double>(0,(sum,v)=>sum+v.$1),closeTo(-35,.01));
    expect(updates.every((v)=>(v.$2-32/109).abs()<.001),isTrue);
    expect(tester.takeException(),isNull);
  });
  test('zoom preserves midpoint and rejects invalid factors', () {
    const domain=ChartStudyDomain(0,100);
    final zoom=domain.zoom(.5);
    expect(zoom.minimum,25);
    expect(zoom.maximum,75);
    expect(domain.zoom(double.nan),same(domain));
    expect(domain.zoom(0),same(domain));
    expect(domain.zoom(.000001).maximum,55);
  });
  test('shared marks require verified timestamps and cannot reveal beyond count', () {
    const viewport=ChartViewport(barWidth:10,scrollBars:0,rightMarginBars:0);
    final times=List.generate(100,(i)=>i+1);
    final marks=ChartSourceTimeGrid.verified(viewport:viewport,
      plotWidth:400,candleCount:50,timestamps:times);
    expect(marks,isNotEmpty);
    expect(marks.every((m)=>m.index<50),isTrue);
    times[marks.first.index]=0;
    expect(ChartSourceTimeGrid.verified(viewport:viewport,
      plotWidth:400,candleCount:50,timestamps:times).length,marks.length-1);
    expect(ChartSourceTimeGrid.verified(viewport:viewport,
      plotWidth:400,candleCount:50,timestamps:[]),isEmpty);
  });
  testWidgets('study axis vertical gesture and double tap are functional', (tester) async {
    var travel=0.0;
    var resets=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SizedBox(
      width:320,height:130,child:ChartStudyPane(study:ChartStudy.rsi,
      lines:[ChartStudyLine('RSI',[30,50,70],0xFF7E57C2)],
      viewport:const ChartViewport(barWidth:10,scrollBars:0,rightMarginBars:0),
      candleCount:3,timestamps:[1,2,3],onAxisDrag:(dy)=>travel+=dy,
      onAxisReset:()=>resets++)))));
    final axis=find.byKey(const Key('study-axis-rsi'));
    final axisSemantics = find.byWidgetPredicate((widget) =>
      widget is Semantics && widget.properties.label == 'مقياس RSI 14');
    expect(axisSemantics, findsOneWidget);
    final properties = tester.widget<Semantics>(axisSemantics).properties;
    expect(properties.onIncrease, isNotNull);
    expect(properties.onDecrease, isNotNull);
    expect(properties.onTap, isNotNull);
    await tester.drag(axis,const Offset(0,-35));
    expect(travel,lessThan(0));
    await tester.tap(axis);
    await tester.pump(const Duration(milliseconds:70));
    await tester.tap(axis);
    await tester.pumpAndSettle();
    expect(resets,1);
    expect(tester.takeException(),isNull);
  });
}
