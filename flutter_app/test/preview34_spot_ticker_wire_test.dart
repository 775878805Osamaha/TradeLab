import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_wire.dart';

const now = 1797637537017;
TradeSymbol symbol(String code, {TradeSource source = TradeSource.binance}) =>
    TradeSymbol(code, code, InstrumentKind.crypto, source,
        spotCatalogAdmitted: true);
String event(String code,
        {String? stream,
        int at = now,
        int? close,
        Map<String, Object?> overrides = const {}}) =>
    jsonEncode({
      'stream': stream ?? '${code.toLowerCase()}@ticker',
      'data': <String, Object?>{
        's': code,
        'e': '24hrTicker',
        'E': at,
        'C': close ?? at - 11,
        'O': (close ?? at - 11) - 86400000,
        'c': '91.50000100',
        'P': '2.25',
        'b': '91.50000100',
        'a': '91.50000101',
        'o': '89.00',
        'h': '93.00',
        'l': '88.00',
        'v': '10.00',
        'q': '915.00001000',
        'w': '91.50000100',
        'n': 20,
        'F': 113,
        'L': 132,
        ...overrides,
      },
    });

void main() {
  final btc = symbol('BTCUSDT');
  final sol = symbol('SOLUSDT');
  test('actual combined ticker topology is canonical and exact', () {
    final plan = Preview34TickerPlan([sol, btc]);
    final target = Uri.parse(
        'https://data-stream.binance.vision/stream?streams=btcusdt@ticker/solusdt@ticker');
    expect(plan.destination.scheme, 'wss');
    expect(plan.destination.port, 443);
    expect(plan.destination.query, target.query);
    expect(plan.permitsUpgrade('GET', target), isTrue);
    expect(plan.permitsUpgrade('GET', target.replace(path: '/ws')), isFalse);
    expect(plan.permitsUpgrade('GET', target.replace(host: 'example.invalid')),
        isFalse);
    expect(
        plan.permitsUpgrade(
            'GET', target.replace(query: '${target.query}&extra=1')),
        isFalse);
    expect(plan.permitsUpgrade('POST', target), isFalse);
    expect(
        plan.permitsUpgrade('GET', target.replace(host: 'stream.binance.com')),
        isFalse,
        reason: 'Only the configured market data origin is permitted');
    expect(() => Preview34TickerPlan([btc, btc]), throwsArgumentError);
    expect(
        () => Preview34TickerPlan(
            [symbol('BTCUSDT', source: TradeSource.ctrader)]),
        throwsArgumentError);
    expect(
        () =>
            Preview34TickerPlan(List.generate(21, (i) => symbol('T${i}USDT'))),
        throwsArgumentError);
  });
  test('independent exact symbol clocks and real provider fields', () {
    final wire = Preview34TickerWire(Preview34TickerPlan([sol, btc]));
    final quote = wire.decode(event('SOLUSDT'), now)!;
    expect(quote.closeTime, now - 11);
    expect(quote.book?.bid, '91.50000100');
    expect(quote.book?.ask, '91.50000101');
    expect(quote.book?.spread, '0.00000001');
    expect(quote.rollingWindow?.last, '91.50000100');
    expect(quote.rollingWindow?.quoteVolume, '915.00001000');
    expect(quote.rollingWindow?.printRange?.last, 132);
    expect(wire.decode(event('SOLUSDT'), now), isNull);
    expect(wire.decode(event('SOLUSDT', at: now + 10, close: now - 12), now),
        isNull);
    expect(wire.decode(event('BTCUSDT'), now)?.symbol, 'BTCUSDT');
    expect(wire.decode(event('BTCUSDT', at: now - 5200), now), isNull);
  });
  test('compact watchlist never presents a positive verified price as zero',
      () {
    final wire = Preview34TickerWire(Preview34TickerPlan([btc]));
    final low = wire.decode(
        event('BTCUSDT', overrides: {
          'c': '0.000000013000',
          'o': '0.0000000120',
          'h': '0.0000000140',
          'l': '0.0000000110',
          'q': '0.000000130000',
          'w': '0.0000000130',
        }),
        now)!;
    expect(low.compactLast, '0.000000013');
  });

  test(
      'wrong symbol, crossed time, stale stream scope and invalid volume fail closed',
      () {
    final wire = Preview34TickerWire(Preview34TickerPlan([btc]));
    for (final payload in [
      event('SOLUSDT'),
      event('BTCUSDT', stream: 'solusdt@ticker'),
      event('BTCUSDT', at: now + 1001),
      event('BTCUSDT', close: now + 1),
      event('BTCUSDT', overrides: {'q': '-0.01'}),
      event('BTCUSDT', overrides: {'q': null}),
      '{}' * 2200,
    ]) {
      expect(() => wire.decode(payload, now), throwsFormatException);
    }
    expect(wire.decode(event('BTCUSDT'), now), isNotNull);
  });
}
