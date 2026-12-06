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
