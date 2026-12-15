import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_closed_refresh.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

MarketBar bar(int t, double p) => MarketBar(t, TradeCandle(p,p,p,p));
void main() {
  test('refresh discards only pre-window data and appends verified overlap', () {
    final original = [bar(2,10),bar(3,20)];
    final result = ChartClosedRefresh.append(original,
      [bar(1,5),bar(2,10),bar(3,20),bar(4,30)],requireOverlap:true);
    expect(result.map((b)=>b.timestamp),[2,3,4]);
    expect(original.length,2);
  });
  test('Binance page gaps cannot advance chart or fabricate continuity', () {
    expect(() => ChartClosedRefresh.append([bar(1,10)], [bar(2,20)],
      requireOverlap:true), throwsA(isA<ChartRefreshIntegrityException>()));
  });
  test('changed overlap and inserted historical bar fail closed', () {
    expect(() => ChartClosedRefresh.append([bar(1,10),bar(3,20)],
      [bar(3,21),bar(4,30)],requireOverlap:true),
      throwsA(isA<ChartRefreshIntegrityException>()));
    expect(() => ChartClosedRefresh.append([bar(1,10),bar(3,20)],
      [bar(2,15),bar(3,20)],requireOverlap:false),
      throwsA(isA<ChartRefreshIntegrityException>()));
  });
  test('cTrader closed sessions may have legitimate timestamp gaps within a verified page', () {
    final result = ChartClosedRefresh.append([bar(1,10)], [bar(1,10),bar(100,20)],
      requireOverlap:true);
    expect(result.map((b)=>b.timestamp),[1,100]);
  });
  test('resume recovers real pages before appending and preserves archived indices',()async{
    final old=[bar(1000,10),bar(2000,20)];
    final latest=[bar(8000,80),bar(9000,90)];
    final cursors=<int>[];
    final recent=await ChartClosedRefresh.recoverRecent(old,latest,olderPage:(before)async{
      cursors.add(before);
      return before==7999?[bar(5000,50),bar(7000,70)]:[bar(2000,20),bar(3000,30)];
    });
    final result=ChartClosedRefresh.append(old,recent,requireOverlap:true);
    expect(cursors,[7999,4999]);
    expect(result.map((b)=>b.timestamp),[1000,2000,3000,5000,7000,8000,9000]);
    expect(result.take(2),old);
    expect(old.length,2);
    expect(()=>recent.add(bar(10000,100)),throwsUnsupportedError);
  });
  test('resume rejects incomplete, stale or conflicting recovery without fabricated prices',()async{
    final old=[bar(1000,10),bar(2000,20)];
    final recent=[bar(8000,80)];
    for(final invalid in [<MarketBar>[],[bar(8000,80)],[bar(1000,10)]]){
      await expectLater(ChartClosedRefresh.recoverRecent(old,recent,
        olderPage:(_)async=>invalid),throwsA(isA<ChartRefreshIntegrityException>()));
    }
    await expectLater(ChartClosedRefresh.recoverRecent(old,[],
      olderPage:(_)async=>throw StateError('unexpected')),throwsA(isA<MarketDataException>()));
    final conflict=await ChartClosedRefresh.recoverRecent(old,recent,
      olderPage:(_)async=>[bar(2000,21)]);
    expect(()=>ChartClosedRefresh.append(old,conflict,requireOverlap:true),
      throwsA(isA<ChartRefreshIntegrityException>()));
  });
  test('resume searches a verified quiet window and still requires exact boundary',()async{
    final old=[bar(1000,10),bar(2000,20)],latest=[bar(8000,80)];
    final cursors=<int>[];
    final recent=await ChartClosedRefresh.recoverRecent(old,latest,
      verifiedEmptyWindowMs:2000,olderPage:(before)async{
        cursors.add(before);
        return before==7999?[]:before==5998?[bar(4000,40)]:[bar(2000,20)];
      });
    expect(cursors,[7999,5998,3999]);
    expect(ChartClosedRefresh.append(old,recent,requireOverlap:true)
      .map((b)=>b.timestamp),[1000,2000,4000,8000]);
    await expectLater(ChartClosedRefresh.recoverRecent(old,latest,
      verifiedEmptyWindowMs:2000,maxPages:2,olderPage:(_)async=>[]),
      throwsA(isA<ChartRefreshIntegrityException>()));
  });
  test('recovery retains the exact rows accepted at each request boundary',
      () async {
    final old = [bar(1000, 10), bar(2000, 20)];
    final latest = [bar(8000, 80), bar(9000, 90)];
    final reusablePage = [bar(5000, 50), bar(7000, 70)];
    final recent = await ChartClosedRefresh.recoverRecent(old, latest,
        olderPage: (before) async {
      if (before == 7999) {
        latest[0] = bar(8000, 81);
        return reusablePage;
      }
      expect(before, 4999);
      reusablePage
        ..clear()
        ..addAll([bar(2000, 20), bar(3000, 30)]);
      return reusablePage;
    });
    expect(recent.map((b) => b.timestamp), [2000, 3000, 5000, 7000, 8000, 9000]);
    expect(recent[4].candle.close, 80);
    expect(ChartClosedRefresh.append(old, recent, requireOverlap: true)
        .map((b) => b.timestamp), [1000, 2000, 3000, 5000, 7000, 8000, 9000]);
  });
  test('multi-page recovery stops at the retained candle budget', () async {
    final old = [bar(1, 10)];
    final latest = List.generate(100001, (i) => bar(100002 + i, 20));
    var requests = 0;
    await expectLater(
      ChartClosedRefresh.recoverRecent(old, latest, olderPage: (cursor) async {
        requests++;
        if (cursor == 1) return old;
        expect(cursor, 100001);
        return List.generate(100000, (i) => bar(2 + i, 20));
      }),
      throwsA(isA<ChartRefreshIntegrityException>().having(
          (e) => e.message, 'message', contains('الذاكرة'))),
    );
    expect(requests, 1);
    expect(old.single.timestamp, 1);
  });
  test('retry backoff, recovery and integrity stop are deterministic', () {
    final now = DateTime.utc(2026,1,1);
    final state = ChartRefreshState();
    expect(state.canAttempt(now),isTrue);
    state.failed(now,'network');
    expect(state.canAttempt(now),isFalse);
    expect(state.canAttempt(now.add(const Duration(seconds:30))),isTrue);
    state.failed(now,'network');
    expect(state.retryAt,now.add(const Duration(seconds:60)));
    state.succeeded(now);
    expect(state.failures,0);
    expect(state.verifiedAt,now);
    state.failed(now,'conflict',integrity:true);
    expect(state.canAttempt(now.add(const Duration(days:1))),isFalse);
    state.reset();
    expect(state.canAttempt(now),isTrue);
  });
}
