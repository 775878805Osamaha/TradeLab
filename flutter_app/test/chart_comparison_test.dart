import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_comparison.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

MarketBar bar(int t, double p) => MarketBar(t, TradeCandle(p,p,p,p));
void main() {
  test('aligns observed timestamps across sources without forward filling', () {
    final c = ChartComparison.align({
      'A': [bar(1, 10), bar(2, 12), bar(3, 15), bar(4, 20)],
      'B': [bar(2, 100), bar(3, 120), bar(5, 200)],
    });
    expect(c.timestamps, [2,3]);
    expect(c.values['A']!.last, closeTo(25, 1e-9));
    expect(c.values['B']!.last, closeTo(20, 1e-9));
  });
  test('three symbols intersect all dates and reset to selected baseline', () {
    final c = ChartComparison.align({
      'A': [bar(1,10),bar(2,20),bar(3,30)],
      'B': [bar(1,20),bar(2,30),bar(3,40)],
      'C': [bar(1,30),bar(2,40),bar(3,50)],
    });
    expect(c.relative('A',2,1), closeTo(50, 1e-9));
    expect(c.relative('B',1,1), 0);
    expect(c.closestIndex(.5,0,2),1);
  });
  test('no common dates never invent data', () {
    expect(ChartComparison.align({'A':[bar(1,10)],'B':[bar(2,20)]}).timestamps,isEmpty);
  });
  test('invalid or duplicate timestamps are rejected', () {
    expect(() => ChartComparison.align({'A':[bar(1,10),bar(1,20)],'B':[bar(1,20)]}),throwsArgumentError);
    expect(() => ChartComparison.align({'A':[bar(1,0)],'B':[bar(1,20)]}),throwsArgumentError);
  });
}
