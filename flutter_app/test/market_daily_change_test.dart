import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

const _dayMs = 86400000;
final _day = DateTime.utc(2026, 12, 7);
final _btc = tradeSymbols.singleWhere((s) => s.code == 'BTCUSDT');
final _eth = tradeSymbols.singleWhere((s) => s.code == 'ETHUSDT');

List<Object> _bar(int openMs, double price, {int duration = _dayMs}) =>
  [openMs, price, price, price, price, '1', openMs + duration - 1];

void main() {
  test('daily watchlist change uses the exact previous UTC close per pair', () async {
    var now = DateTime.utc(2026, 12, 7, 12);
    final requests = <Uri>[];
    final market = MarketController(clock: () => now, api: MarketApi(
      client: MockClient((r) async {
        requests.add(r.url);
        final code = r.url.queryParameters['symbol'];
        if (r.url.path.endsWith('/ticker/price')) {
          return http.Response(jsonEncode({'symbol': code,
            'price': code == 'BTCUSDT' ? '110' : '45'}), 200);
        }
        final start = _day.millisecondsSinceEpoch - _dayMs;
        return http.Response(jsonEncode([_bar(start, code == 'BTCUSDT' ? 100 : 50)]), 200);
      }),
    ));
    addTearDown(market.dispose);
    await market.refreshQuotes();
    expect(requests, hasLength(4));
    final bars = requests.where((r) => r.path.endsWith('/klines')).toList();
    expect(bars, hasLength(2));
    for (final request in bars) {
      expect(request.queryParameters['interval'], '1d');
      expect(request.queryParameters['limit'], '1');
      expect(request.queryParameters['endTime'], '${_day.millisecondsSinceEpoch - 1}');
    }
    expect(market.dailyChangeFor(_btc), (amount: 10.0, percent: 10.0));
    expect(market.dailyChangeFor(_eth), (amount: -5.0, percent: -10.0));
    expect(market.dailyChangeFor(tradeSymbols.first), isNull);
    now = _day.add(const Duration(days: 1));
    expect(market.dailyChangeFor(_btc), isNull);
    expect(market.cryptoPrices['BTCUSDT'], 110);
  });

  test('stale, truncated and unavailable daily bars never erase a valid last quote', () async {
    for (final mode in ['stale', 'truncated', 'offline']) {
      final market = MarketController(clock: () => _day, api: MarketApi(
        client: MockClient((r) async {
          final code = r.url.queryParameters['symbol'];
          if (r.url.path.endsWith('/ticker/price')) {
            return http.Response(jsonEncode({'symbol': code, 'price': '110'}), 200);
          }
          if (mode == 'offline') return http.Response('{}', 503);
          final yesterday = _day.millisecondsSinceEpoch - _dayMs;
          final row = mode == 'stale' ? _bar(yesterday - _dayMs, 100)
              : _bar(yesterday, 100, duration: _dayMs ~/ 2);
          return http.Response(jsonEncode([row]), 200);
        }),
      ));
      addTearDown(market.dispose);
      await market.refreshQuotes();
      expect(market.cryptoPrices['BTCUSDT'], 110, reason: mode);
      expect(market.dailyChangeFor(_btc), isNull, reason: mode);
    }
  });

  test('a midnight-crossing refresh never pairs the new quote with the old close', () async {
    var now = DateTime.utc(2026, 12, 7, 23, 59);
    final market = MarketController(clock: () => now, api: MarketApi(
      client: MockClient((r) async {
        final code = r.url.queryParameters['symbol'];
        if (r.url.path.endsWith('/ticker/price')) {
          now = _day.add(const Duration(days: 1));
          return http.Response(jsonEncode({'symbol': code, 'price': '110'}), 200);
        }
        return http.Response(jsonEncode([_bar(_day.millisecondsSinceEpoch - _dayMs, 100)]), 200);
      }),
    ));
    addTearDown(market.dispose);
    await market.refreshQuotes();
    expect(market.cryptoPrices['BTCUSDT'], 110);
    expect(market.dailyChangeFor(_btc), isNull);
  });
}
