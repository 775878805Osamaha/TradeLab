import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_catalog.dart';
import 'package:tradelab_flutter/chart/chart_study_appearance.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_layout_library.dart';

void main(){
  test('catalog supports English Arabic category and favorites intersections',(){
    expect(StudyCatalog.filter('relative strength'),[ChartStudy.rsi]);
    expect(StudyCatalog.filter('القوة النسبية'),[ChartStudy.rsi]);
    expect(StudyCatalog.filter('adx'),[ChartStudy.dmi]);
    expect(StudyCatalog.filter('',categoryFilter:StudyCategory.volatility),
      [ChartStudy.atr,ChartStudy.choppiness]);
    expect(StudyCatalog.filter('rsi',favorites:{ChartStudy.macd}),isEmpty);
    expect(StudyCatalog.filter(''),ChartStudy.values);
  });
  test('style roundtrip preserves legacy presets and immutable calculation values',(){
    const style=StudyAppearance(color:0xFFEF5350,width:3,guides:false,values:false);
    final settings=ChartIndicatorPreferences(active:[ChartStudy.rsi],
      appearance:{ChartStudy.rsi:style,ChartStudy.macd:style});
    final p=ChartLayoutLibrary().put('styled',ChartLayoutPreset(indicators:settings));
    expect(ChartLayoutLibrary.decode(p.encode()).items['styled']!.indicators.appearance,
      {ChartStudy.rsi:style});
    expect(StudyAppearance.decode({'color':1,'width':3,'guides':true,'values':true}),isNull);
    final line=ChartStudyLine('RSI',[12,34],0xFF7E57C2);
    expect(style.colorFor(ChartStudy.rsi,line,1,primary:true),0xFFEF5350);
    expect(line.values,[12,34]);
    expect(line.argb,0xFF7E57C2);
    expect(ChartIndicatorPreferences().encode(),isNot(contains('appearance')));
  });
  test('individual plot settings roundtrip without changing native series',(){
    final style=StudyAppearance.standard.withPlot('Signal',
      const StudyPlotStyle(visible:false,color:0xFFEF5350,width:3))
      .withPlot('Histogram',const StudyPlotStyle(color:0xFF2962FF))
      .copyWith(legendValues:false,collapsed:true);
    expect(style.visible('Signal'),isFalse);
    expect(style.collapsed,isTrue);
    expect(style.copyWith(collapsed:false).visible('Signal'),isFalse);
    expect(style.widthFor('Signal'),3);
    final line=ChartStudyLine('Histogram',[2,-1],0xFF26A69A,histogram:true);
    expect(style.colorFor(ChartStudy.macd,line,1,primary:false),0xFF2962FF);
    expect(line.values,[2,-1]);
    expect(StudyAppearance.decode(style.toJson(),study:ChartStudy.macd),style);
    expect(StudyAppearance.decode(style.toJson(),study:ChartStudy.rsi),isNull);
    expect(style.withPlot('Signal',const StudyPlotStyle()).visible('Signal'),isTrue);
    final preset=ChartLayoutLibrary().put('plots',ChartLayoutPreset(indicators:
      ChartIndicatorPreferences(active:[ChartStudy.macd],appearance:{ChartStudy.macd:style})));
    expect(ChartLayoutLibrary.decode(preset.encode()).items['plots']!.indicators.appearance[ChartStudy.macd],style);
    for(final study in ChartStudy.values){
      expect(StudyAppearance.plotNames(study),ChartStudyEngine.calculate([],study).map((l)=>l.name).toList());
    }
  });
  testWidgets('MACD plot visibility is editable and preserved on apply',(tester)async{
    StudyAppearance? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(onPressed:()async{result=await showDialog<StudyAppearance>(context:context,
        builder:(_)=>const StudyAppearanceDialog(study:ChartStudy.macd,initial:StudyAppearance.standard));},
        child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    final control=find.byKey(const Key('study-plot-visible-Signal'));
    await tester.ensureVisible(control);await tester.pumpAndSettle();
    await tester.tap(control);await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-appearance-apply')));
    await tester.pumpAndSettle();
    expect(result?.visible('Signal'),isFalse);
    expect(result?.visible('MACD'),isTrue);
    expect(tester.takeException(),isNull);
  });
  testWidgets('catalog search star and add operate without duplicates',(tester)async{
    final added=<ChartStudy>[],stars=<ChartStudy>[];
    await tester.pumpWidget(MaterialApp(home:StudyCatalogPage(active:{},favorites:{},
      onAdd:added.add,onFavorite:stars.add)));
    await tester.enterText(find.byKey(const Key('study-catalog-search')),'rsi');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-catalog-star-rsi')));
    await tester.tap(find.byKey(const Key('study-catalog-add-rsi')));
    await tester.pumpAndSettle();
    expect(added,[ChartStudy.rsi]);expect(stars,[ChartStudy.rsi]);
    expect(tester.widget<IconButton>(find.byKey(const Key('study-catalog-add-rsi'))).onPressed,isNull);
    await tester.tap(find.byKey(const Key('study-catalog-favorites')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('study-catalog-item-rsi')),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('appearance applies an explicit draft',(tester)async{
    StudyAppearance? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(onPressed:()async{result=await showDialog<StudyAppearance>(context:context,
        builder:(_)=>const StudyAppearanceDialog(study:ChartStudy.rsi,initial:StudyAppearance.standard));},
        child:const Text('open'))))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('study-width-3.0')));
    await tester.ensureVisible(find.byKey(const Key('study-guides-toggle')));
    await tester.tap(find.byKey(const Key('study-guides-toggle')));
    await tester.tap(find.byKey(const Key('study-appearance-apply')));
    await tester.pumpAndSettle();
    expect(result,const StudyAppearance(width:3,guides:false));
    expect(tester.takeException(),isNull);
  });
}
