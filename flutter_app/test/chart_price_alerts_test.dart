import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_price_alerts.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

MarketBar bar(int t, double p) => MarketBar(t, TradeCandle(p,p,p,p));
void main() {
  test('persisted alerts restore active, paused and triggered state without duplicate firing', () async {
    String? saved;
    final book = ChartAlertBook(write: (raw) async { saved = raw; });
    book.arm('A', 100, ChartAlertDirection.above, bar(1,90));
    book.arm('B', 80, ChartAlertDirection.below, bar(1,90));
    book.arm('C', 100, ChartAlertDirection.above, bar(1,90));
    expect(book.pause(2,'B'),isTrue);
    expect(book.observe('C',[bar(2,105)]).single.triggeredAt,2);
    await book.pendingWrites;
    book.dispose();
    final restored = ChartAlertBook(read: () async => saved, write: (raw) async { saved = raw; });
    addTearDown(restored.dispose);
    expect(restored.ready,isFalse);
    expect(restored.arm('A',110,ChartAlertDirection.above,bar(1,90)),isFalse);
    await restored.restore();
    expect(restored.ready,isTrue);
    expect(restored.items.map((a)=>a.id),[1,2,3]);
    expect(restored.items[1].paused,isTrue);
    expect(restored.items[2].triggered,isTrue);
    expect(restored.observe('C',[bar(3,120)]),isEmpty);
    expect(restored.observe('A',[bar(2,100)]).single.id,1);
    expect(restored.arm('A',110,ChartAlertDirection.above,bar(2,100)),isTrue);
    expect(restored.items.last.id,4);
    await restored.pendingWrites;
  });

  test('chart guides are unique, sorted, scoped and absent when paused or triggered', () {
    final book = ChartAlertBook();
    addTearDown(book.dispose);
    book.arm('A',120,ChartAlertDirection.above,bar(1,90));
    book.arm('A',100,ChartAlertDirection.above,bar(1,90));
    book.arm('A',100,ChartAlertDirection.above,bar(1,90));
    book.arm('B',80,ChartAlertDirection.below,bar(1,90));
    expect(book.levels('A'),[100.0,120.0]);
    book.pause(1,'A');
    expect(book.levels('A'),[100.0]);
    expect(book.observe('A',[bar(2,105)]).length,2);
    expect(book.levels('A'),isEmpty);
    expect(book.levels('B'),[80.0]);
  });

  test('pause and rearm never trigger using paused history or another scope', () {
    final book = ChartAlertBook();
    addTearDown(book.dispose);
    book.arm('A',100,ChartAlertDirection.above,bar(1,90));
    expect(book.pause(1,'B'),isFalse);
    expect(book.pause(1,'A'),isTrue);
    expect(book.observe('A',[bar(2,120)]),isEmpty);
    expect(book.rearm(1,'A',bar(3,110)),isTrue);
    expect(book.observe('A',[bar(2,90),bar(3,120),bar(4,130)]),isEmpty);
    expect(book.observe('A',[bar(5,90),bar(6,100)]).single.triggeredAt,6);
    expect(book.rearm(1,'A',bar(5,90)),isFalse);
  });

  test('unreadable storage is not overwritten with an empty alert book', () async {
    var writes = 0;
    final book = ChartAlertBook(read: () async => 'corrupt', write: (_) async { writes++; });
    addTearDown(book.dispose);
    await book.restore();
    expect(book.storageAvailable,isFalse);
    expect(book.arm('A',100,ChartAlertDirection.above,bar(1,90)),isTrue);
    await book.pendingWrites;
    expect(writes,0);
  });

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
