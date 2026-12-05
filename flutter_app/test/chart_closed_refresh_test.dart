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
  test('cTrader closed sessions may have legitimate timestamp gaps', () {
    final result = ChartClosedRefresh.append([bar(1,10)], [bar(100,20)],
      requireOverlap:false);
    expect(result.map((b)=>b.timestamp),[1,100]);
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
