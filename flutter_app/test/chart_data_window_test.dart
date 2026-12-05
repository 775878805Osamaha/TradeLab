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
