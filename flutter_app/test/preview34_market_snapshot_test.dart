import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';

void main() {
  TradeSymbol select(String code) =>
      tradeSymbols.firstWhere((s) => s.code == code);
  final btc = select('BTCUSDT'),
      eth = select('ETHUSDT'),
      gold = select('XAUUSD');
  const now = 1710000000000;
  test(
    'a table snapshot shares order, validity and display data at one clock',
    () {
      final rows = previewMarketSnapshot(
        [gold, btc, eth],
        {
          'BTCUSDT': const PreviewMarketStat('BTCUSDT', 40000, 2, now - 90000),
          'ETHUSDT': const PreviewMarketStat('ETHUSDT', 2000, -1, now),
          'XAUUSD': const PreviewMarketStat('XAUUSD', 2400, 10, now),
        },
        now,
        sort: PreviewMarketSort.price,
        descending: false,
      );
      expect(rows.map((r) => r.symbol.code), ['ETHUSDT', 'BTCUSDT', 'XAUUSD']);
      expect(rows.map((r) => r.stat?.last), [2000, 40000, null]);
    },
  );

  test(
    'rejects crossed symbols, stale and invalid fields in either sort order',
    () {
      final quotes = {
        'BTCUSDT': const PreviewMarketStat('ETHUSDT', 90000, 99, now),
        'ETHUSDT': const PreviewMarketStat('ETHUSDT', 2000, -1, now - 90001),
        'XAUUSD': const PreviewMarketStat('XAUUSD', 2400, 10, now),
      };
      for (final descending in [true, false]) {
        final got = previewMarketSnapshot(
          [gold, eth, btc],
          quotes,
          now,
          sort: PreviewMarketSort.change,
          descending: descending,
        );
        expect(got.map((r) => r.symbol.code), ['BTCUSDT', 'ETHUSDT', 'XAUUSD']);
        expect(got.every((r) => r.stat == null), isTrue);
      }
    },
  );

  test('listed order is stable, including rows without a provider quote', () {
    final original = [eth, gold, btc];
    final rows = previewMarketSnapshot(
      original,
      {},
      now,
      sort: PreviewMarketSort.listed,
      descending: true,
    );
    expect(rows.map((r) => r.symbol), original);
    expect(() => rows.clear(), throwsUnsupportedError);
  });
}
