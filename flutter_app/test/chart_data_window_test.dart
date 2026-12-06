import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_data_window.dart';
import 'package:tradelab_flutter/chart/chart_data_window_page.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main(){
  ChartDataWindow sample()=>ChartDataWindow(
    candles:[TradeCandle(10,13,9,12),TradeCandle(12,15,11,14)],
    timestamps:[1000,2000,3000],series:{'RSI':[null,67,99]},
    symbol:'BTCUSDT',source:'binance',timeframe:'1m',replay:true,selected:1);
  test('inspection copies only revealed values and never substitutes missing indicators',(){
    final d=sample();
    expect(d.timestamps,[1000,2000]);
    expect(d.series['RSI'],[null,67]);
    expect(d.valuesAt(0)['RSI'],isNull);
    expect(d.valuesAt(1)['Change'],2);
    expect(d.valuesAt(1)['Change %'],closeTo(100/6,1e-9));
    expect(d.copyAt(1),contains('RSI\t67.0'));
    expect(()=>d.valuesAt(2),throwsRangeError);
    expect(()=>d.candles.add(TradeCandle(1,1,1,1)),throwsUnsupportedError);
    expect(d.timestampAt(2),isNull);
  });
  test('range CSV is exact and bounds cannot expose unrevealed candles',(){
    final d=sample();
    final rows=d.csv(0,1).trim().split('\n');
    expect(rows.length,3);
    expect(rows.first,contains('"RSI"'));
    expect(rows[1],endsWith(',""'));
    expect(rows[2],endsWith(',"67.0"'));
    expect(d.statistics(0,1).high,15);
    expect(d.statistics(0,1).low,9);
    expect(d.statistics(0,1).changePercent,closeTo(40,1e-9));
    expect(()=>d.csv(0,2),throwsRangeError);
    expect(()=>d.statistics(-1,1),throwsRangeError);
    final oversized=ChartDataWindow(candles:List.filled(5001,d.candles.first),
      timestamps:[],series:{},symbol:'A',source:'B',timeframe:'1m',replay:false,selected:0);
    expect(()=>oversized.csv(0,5000),throwsRangeError);
  });
  test('return navigation identifies original candle after prepend, rejects ambiguity',(){
    final d=sample();
    expect(d.locate(1,[TradeCandle(5,6,4,5),...d.candles],[500,1000,2000]),2);
    expect(d.locate(1,[TradeCandle(12,15,11,14),TradeCandle(12,15,11,14)],[2000,2000]),isNull);
    expect(d.locate(1,[TradeCandle(12,15,11,14),TradeCandle(12,15,11,14),d.candles[1]],
      [2000,2000,2000]),2);
    expect(d.locate(1,[d.candles[1],d.candles[1]],[2000,2000]),isNull);
    expect(d.locate(1,[TradeCandle(12,15,11,13)],[2000]),isNull);
    expect(d.locate(2,d.candles,d.timestamps),isNull);
  });
  test('Heikin Ashi separates original prices, limits future data and protects reserved columns',(){
    final d=ChartDataWindow(candles:[TradeCandle(10,14,9,11)],
      sourceCandles:[TradeCandle(12,15,10,14),TradeCandle(99,100,98,99)],
      timestamps:[1000,2000],series:{'Close':[999],'Source Close':[999],'RSI':[30,99]},
      symbol:'BTCUSDT',source:'binance',timeframe:'1m',replay:true,selected:0,
      priceKind:'Heikin-Ashi');
    expect(d.hasSourcePrices,isTrue);
    expect(d.sourceCandles!.length,1);
    expect(d.valuesAt(0)['Close'],11);
    expect(d.valuesAt(0)['Source Close'],14);
    expect(d.statistics(0,0).close,11);
    expect(d.statistics(0,0,source:true).close,14);
    expect(d.csv(0,0),contains('"Source Close"'));
    expect(d.csv(0,0),isNot(contains('999.0')));
    expect(()=>d.statistics(0,1,source:true),throwsRangeError);
    expect(()=>sample().statistics(0,1,source:true),throwsStateError);
  });
  testWidgets('range controls calculate selected rows and offer bounded export',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartDataRangePage(data:sample(),selected:1)));
    expect(find.byKey(const Key('chart-range-slider')),findsOneWidget);
    expect(find.text('2 شمعة'),findsOneWidget);
    final copy=find.byKey(const Key('chart-range-copy'));
    await tester.scrollUntilVisible(copy,150);
    expect(tester.widget<FilledButton>(copy).onPressed,isNotNull);
    expect(tester.takeException(),isNull);
  });
  testWidgets('data window steps and cannot advance beyond revealed bars',(tester)async{
    await tester.pumpWidget(MaterialApp(home:ChartDataWindowPage(data:sample())));
    expect(find.text('2 / 2'),findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chart-data-next'))).onPressed,isNull);
    await tester.tap(find.byKey(const Key('chart-data-prev')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'),findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('chart-data-prev'))).onPressed,isNull);
    expect(tester.widget<SelectableText>(find.byKey(const ValueKey('chart-data-RSI'))).data,'—');
    expect(tester.takeException(),isNull);
  });
}
