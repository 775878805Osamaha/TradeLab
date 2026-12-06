import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_bookmarks.dart';
import 'package:tradelab_flutter/chart/chart_bookmarks_page.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';

void main(){
  test('bookmarks keep provider account timeframe scope and update without duplication',(){
    final b=ChartBookmarkBook().save('ctrader:1:XAUUSD:1m',1000,' First ')
      .save('ctrader:2:XAUUSD:1m',1000,'Other')
      .save('ctrader:1:XAUUSD:1m',1000,'Renamed');
    final stored=ChartBookmarkBook.decode(b.encode());
    expect(stored.items.length,2);
    expect(stored.forScope('ctrader:1:XAUUSD:1m').single.name,'Renamed');
    expect(stored.forScope('ctrader:2:XAUUSD:1m').single.name,'Other');
    expect(stored.remove('ctrader:1:XAUUSD:1m',1000).items.length,1);
    expect(()=>b.save('A',0,'bad'),throwsFormatException);
    expect(()=>ChartBookmarkBook.decode('broken'),throwsFormatException);
  });
  test('exact bookmark lookup never returns hidden bars or duplicate timestamps',(){
    expect(ChartBookmarkBook.locate(3000,[1000,2000,3000],2),isNull);
    expect(ChartBookmarkBook.locate(2000,[1000,2000,3000],2),1);
    expect(ChartBookmarkBook.locate(2000,[1000,2000,2000],3),isNull);
    expect(ChartBookmarkBook.locate(0,[0],1),isNull);
  });
  test('bookmark memo avoids full history scans on every viewport update',(){
    final book=ChartBookmarkBook().save('A',9000,'nine');
    final times=List.generate(1000,(i)=>(i+1)*1000);
    final memo=ChartBookmarkMemo();
    List<ChartBookmarkMark> marks(ChartViewport v,{String scope='A',bool replay=false})=>
      memo.valuesFor(book,scope:scope,times:times,count:times.length,viewport:v,
        plotWidth:300,replay:replay,range:false);
    for(var i=0;i<200;i++){
      marks(ChartViewport(barWidth:10,scrollBars:i.toDouble()));
    }
    expect(memo.resolutions,1);
    expect(marks(const ChartViewport(barWidth:10,scrollBars:980)),[(index:8,name:'nine')]);
    expect(marks(const ChartViewport(barWidth:10,scrollBars:980),replay:true),isEmpty);
    expect(memo.resolutions,1);
    expect(marks(const ChartViewport(),scope:'B'),isEmpty);
    expect(memo.resolutions,2);
  });
  test('visible marks use confirmed unique bars and exclude replay and other scope',(){
    final book=ChartBookmarkBook().save('A',1000,'first').save('A',2000,'second')
      .save('B',3000,'other').save('A',4000,'future');
    List<ChartBookmarkMark> marks({bool replay=false,bool range=false,List<int> times=const [1000,2000,3000,4000]})=>
      book.visibleMarks(scope:'A',times:times,count:3,
        viewport:const ChartViewport(barWidth:10),plotWidth:100,replay:replay,range:range);
    expect(marks(),[(index:0,name:'first'),(index:1,name:'second')]);
    expect(marks(replay:true),isEmpty);
    expect(marks(range:true),isEmpty);
    expect(marks(times:[1000,1000,3000]),isEmpty);
  });
  testWidgets('failed write does not display an unpersisted bookmark',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartBookmarksPage(
      book:ChartBookmarkBook(),scope:'A',timestamps:const [1000],
      revealedCount:1,selected:0,onSave:(_)async=>false)));
    await tester.tap(find.byKey(const Key('chart-bookmark-add')));await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-bookmark-name')),'Unsaved');
    await tester.tap(find.byKey(const Key('chart-bookmark-save')));await tester.pumpAndSettle();
    expect(find.text('Unsaved'),findsNothing);
    expect(find.textContaining('تعذر حفظ العلامة'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('save actual selected candle then open it by exact timestamp',(tester)async{
    ChartBookmarkBook saved=ChartBookmarkBook();
    int? result;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:
      TextButton(child:const Text('open'),onPressed:()async{
        result=await Navigator.of(context).push(MaterialPageRoute<int>(
          builder:(_)=>ChartBookmarksPage(book:saved,scope:'binance:public:BTCUSDT:1m',
            timestamps:const [1000,2000],revealedCount:2,selected:1,
            onSave:(next)async{saved=next;return true;})));
      })))));
    await tester.tap(find.text('open'));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-bookmark-add')));await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-bookmark-name')),'Pivot');
    await tester.tap(find.byKey(const Key('chart-bookmark-save')));await tester.pumpAndSettle();
    expect(saved.items.single.timestamp,2000);
    expect(find.text('Pivot'),findsOneWidget);
    await tester.tap(find.byKey(const Key('chart-bookmark-2000')));await tester.pumpAndSettle();
    expect(result,2000);
    expect(tester.takeException(),isNull);
  });
}
