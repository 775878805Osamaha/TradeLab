import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';

void main() {
  const timestamp = 1760000000000;
  final valid = <String, dynamic>{
    'symbol': 'BTCUSDT',
    'lastPrice': '925.01',
    'priceChangePercent': '-1.25',
    'closeTime': timestamp
  };

  test('ticker represents the provider last and rolling change', () {
    final stat = PreviewMarketStat.decode('BTCUSDT', valid, timestamp + 20);
    expect(stat.last, 925.01);
    expect(stat.changePercent, -1.25);
    expect(stat.freshAt(timestamp + 90001), isFalse);
  });

  test('stale, future, other-symbol and nonnumeric snapshots fail closed', () {
    for (final overrides in [
      {'closeTime': timestamp - 90001},
      {'closeTime': timestamp + 5001},
      {'symbol': 'ETHUSDT'},
      {'lastPrice': 'NaN'},
      {'priceChangePercent': 'Infinity'},
    ]) {
      expect(
          () => PreviewMarketStat.decode(
              'BTCUSDT', {...valid, ...overrides}, timestamp),
          throwsFormatException);
    }
  });

  test('catalog remains allowlisted and searchable across languages and venue',
      () {
    final bitcoin = tradeSymbols.singleWhere((s) => s.code == 'BTCUSDT');
    expect(previewMatches(bitcoin, 'bitcoin'), isTrue);
    expect(previewMatches(bitcoin, 'بيتكوين'), isTrue);
    expect(previewMatches(bitcoin, 'binance'), isTrue);
    expect(previewMatches(bitcoin, 'ctrader'), isFalse);
  });
}
