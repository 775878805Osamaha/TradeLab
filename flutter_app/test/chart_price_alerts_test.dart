import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_price_alerts.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

MarketBar bar(int t, double p) => MarketBar(t, TradeCandle(p,p,p,p));
void main() {
  test('one-shot upward alert ignores old bars and duplicate observations', () {
    final book = ChartAlertBook();
    addTearDown(book.dispose);
    expect(book.arm('A', 100, ChartAlertDirection.above, bar(10,90)),isTrue);
    expect(book.observe('A',[bar(9,120),bar(10,120)]),isEmpty);
    expect(book.observe('A',[bar(11,99)]),isEmpty);
    final hits=book.observe('A',[bar(12,100),bar(13,120)]);
    expect(hits.single.triggeredAt,12);
    expect(hits.single.triggeredPrice,100);
    expect(book.observe('A',[bar(14,99),bar(15,120)]),isEmpty);
  });
  test('downward crossing is isolated by source scope', () {
    final book=ChartAlertBook();
    addTearDown(book.dispose);
    book.arm('A',100,ChartAlertDirection.below,bar(1,110));
    expect(book.observe('B',[bar(2,90)]),isEmpty);
    expect(book.observe('A',[bar(2,100)]).single.active,isFalse);
  });
  test('arming above an already exceeded threshold waits for a genuine recross', () {
    final book=ChartAlertBook();
    addTearDown(book.dispose);
    book.arm('A',100,ChartAlertDirection.above,bar(1,110));
    expect(book.observe('A',[bar(2,120)]),isEmpty);
    expect(book.observe('A',[bar(3,90),bar(4,100)]).single.triggeredAt,4);
  });
  test('invalid targets and source baseline are rejected', () {
    final book=ChartAlertBook();
    addTearDown(book.dispose);
    expect(book.arm('A',double.nan,ChartAlertDirection.above,bar(1,90)),isFalse);
    expect(book.arm('A',100,ChartAlertDirection.above,bar(0,90)),isFalse);
    expect(book.items,isEmpty);
  });
}
