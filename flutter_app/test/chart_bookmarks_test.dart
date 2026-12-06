import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_bookmarks.dart';
import 'package:tradelab_flutter/chart/chart_bookmarks_page.dart';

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
