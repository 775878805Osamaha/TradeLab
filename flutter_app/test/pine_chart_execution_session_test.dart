import 'dart:collection';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_indicator_library.dart';
import 'package:tradelab_flutter/chart/chart_indicator_library_sheet.dart';
import 'package:tradelab_flutter/chart/pine_chart_execution_session.dart';
import 'package:tradelab_flutter/chart/pine_execution_context.dart';
import 'package:tradelab_flutter/chart/pine_runtime_core.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
class Poison extends ListBase<TradeCandle>{
  Poison(this.bars,this.cutoff);
  final List<TradeCandle> bars;final int cutoff;
  @override int get length=>bars.length;
  @override set length(int n)=>throw UnsupportedError('readonly');
  @override TradeCandle operator[](int i){if(i>=cutoff)throw StateError('future read');return bars[i];}
  @override void operator[]=(int i,TradeCandle b)=>throw UnsupportedError('readonly');
}
const source='''//@version=6
indicator("Preview")
plot(close)
var table t=table.new(position.top_right,2,1)
table.cell(t,0,0,"الإغلاق",text_color=color.white)
table.cell(t,1,0,str.tostring(close,"#"))''';
final bars=[for(var i=0;i<5;i++)TradeCandle(i+1.0,i+2.0,i.toDouble(),i+1.0,timestampMs:i*60000)];
PineChartExecutionSession make()=>PineChartExecutionSession(source:source,context:PineExecutionContext(timeframePeriod:'1',isStandard:true));
void main(){
  test('ordinary chart gets all closed bars; Replay gets only revealed bars',(){
    List<TradeCandle>? select({bool replay=false,int count=2,bool verified=true,
      bool standard=true,bool loading=false,bool playing=false,bool selecting=false,
      int? step=60000,List<TradeCandle>? input}) => selectHistoricalPinePrefix(
      closedSource:input??bars,sourceVerified:verified,standardCandles:standard,
      loading:loading,stepMs:step,replay:replay,playing:playing,
      selectingStart:selecting,revealed:count);
    expect(select()!.length,5);
    final prefix=select(replay:true,input:Poison(bars,2))!;
    expect(prefix.length,2);
    final session=make();
    try{
      session.replacePrefix(prefix,prefix.length);
      expect(session.snapshot().plots.single.values,[1,2]);
      session.replacePrefix(select()!,5);
      expect(session.snapshot().plots.single.values,[1,2,3,4,5]);
    }finally{session.close();}
    expect(select(replay:true,count:0),isNull);
    expect(select(replay:true,count:6),isNull);
    expect(select(verified:false),isNull);
    expect(select(standard:false),isNull);
    expect(select(loading:true),isNull);
    expect(select(replay:true,playing:true),isNull);
    expect(select(replay:true,selecting:true),isNull);
    expect(select(step:86400000),isNull);
    expect(select(step:1000),isNull);
    expect(select(step:null),isNull);
    expect(select(input:[]),isNull);
  });
  testWidgets('ordinary chart catalog labels static historical snapshot',(tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final s=make();s.replacePrefix(bars,5);final result=s.snapshot();s.close();
    const script=ChartSavedIndicatorScript(id:'script-live-preview',name:'Historical test',source:source);
    int changed=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ChartIndicatorLibrarySheet(
      initial:const ChartIndicatorLibraryState(scripts:[script]),initialTab:1,
      previewReplay:false,onChange:(_)=>changed++,
      previewScript:(_)=>Future.value(result)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('indicator-preview-script-live-preview')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ليست تحديثًا حيًا'),findsOneWidget);
    expect(find.text('الشموع: 5'),findsOneWidget);
    expect(changed,0);
    expect(tester.takeException(),isNull);
  });
  test('stage 6 opt-in session rebuild, incremental append and failure guard',(){
    final a=make(),b=make();
    try{
      a.replacePrefix(Poison(bars,2),2);b.replacePrefix(Poison(bars,1),1);
      expect(a.snapshot().plots.single.values,[1,2]);expect(b.snapshot().plots.single.values,[1]);
      final previous=a.snapshot();a.advance(bars[2]);
      expect(a.snapshot().display.tables.single.cells[(1,0)]!.text,'3');
      expect(previous.display.tables.single.cells[(1,0)]!.text,'2');
      a.replacePrefix(Poison(bars,1),1);
      expect(a.snapshot().plots.single.values,[1]);
      expect(()=>a.advance(bars[0]),throwsA(isA<PineRuntimeException>()));
      expect(()=>a.snapshot(),throwsA(isA<PineRuntimeException>()));
      a.replacePrefix(Poison(bars,4),4);
      expect(a.snapshot().plots.single.values,[1,2,3,4]);
      expect(b.snapshot().plots.single.values,[1]);
    }finally{a.close();b.close();}
  });
  test('missing verified metadata does not silently run external security or strategy',(){
    final ctx=PineExecutionContext(ticker:'XAUUSD',timeframePeriod:'60',isStandard:true);
    const external='''//@version=6
indicator("External")
plot(request.security("OANDA:XAGUSD","60",close))''';
    expect(()=>PineChartExecutionSession(source:external,context:ctx),throwsA(isA<PineRuntimeException>()));
    const strategy='''//@version=6
strategy("No broker config")
strategy.entry("L",strategy.long)''';
    expect(()=>PineChartExecutionSession(source:strategy,context:ctx),throwsA(isA<PineRuntimeException>()));
  });
  testWidgets('catalog preview displays actual table without activating saved script',(tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final s=make();s.replacePrefix(bars,2);final result=s.snapshot();s.close();
    const script=ChartSavedIndicatorScript(id:'script-preview',name:'Preview test',source:source);
    int changed=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ChartIndicatorLibrarySheet(
      initial:const ChartIndicatorLibraryState(scripts:[script]),initialTab:1,
      onChange:(_)=>changed++,previewScript:(_)=>Future.value(result)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('indicator-preview-script-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pine-confirmed-preview-dialog')),findsOneWidget);
    expect(find.byKey(const Key('pine-preview-table-0')),findsOneWidget);
    expect(find.text('الإغلاق'),findsOneWidget);
    expect(find.text('الشموع: 2'),findsOneWidget);
    expect(changed,0);
    expect(tester.takeException(),isNull);
  });
}
