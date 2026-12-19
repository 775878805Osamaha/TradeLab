/// Run with Dart after pub get. Mock HTTPS payloads are not live provider
/// evidence: this checks the actual Preview REST/WS route contracts only.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../lib/data/tradelab_data.dart';
import '../lib/engineering_preview/preview34_closed_candles.dart';
import '../lib/engineering_preview/preview34_live_candles.dart';

void check(bool passed, String reason) {
  if (!passed) throw StateError(reason);
}

Future<void> main() async {
  const btc = TradeSymbol(
    'BTCUSDT',
    'Bitcoin',
    InstrumentKind.crypto,
    TradeSource.binance,
  );
  const gold = TradeSymbol(
    'XAUUSD',
    'Gold',
    InstrumentKind.gold,
    TradeSource.ctrader,
  );
  const intervals = {'2h': 120, '6h': 360, '8h': 480, '12h': 720};
  final result = <String, Object>{};
  for (final entry in intervals.entries) {
    final period = entry.value * 60000;
    final cutoff = DateTime.utc(2026, 12, 12).millisecondsSinceEpoch;
    final now = DateTime.fromMillisecondsSinceEpoch(
      cutoff + 60000,
      isUtc: true,
    );
    List<Object> candle(int open) => [
      open,
      '100',
      '103',
      '99',
      '102',
      '8',
      open + period - 1,
      '799',
      3,
      '4',
      '401',
      '0',
    ];
    final api = Preview34ClosedCandles(
      clock: () => now,
      client: MockClient((request) async {
        check(
          request.url.scheme == 'https' &&
              request.url.host == 'api.binance.com' &&
              request.url.path == '/api/v3/klines' &&
              !request.followRedirects,
          'official fixed REST route',
        );
        final query = request.url.queryParameters;
        check(
          query['interval'] == entry.key &&
              query['symbol'] == btc.code &&
              query['limit'] == '256' &&
              query['endTime'] == '${cutoff - 1}',
          'provider bucket and prior closed endTime must match',
        );
        return http.Response(
          jsonEncode([candle(cutoff - 2 * period), candle(cutoff - period)]),
          200,
          headers: {'date': HttpDate.format(now)},
        );
      }),
    );
    try {
      final candleRows = await api.load(btc, entry.key);
      final live = Preview34LivePair(btc, entry.key);
      check(
        candleRows.length == 2 &&
            candleRows.last.timestamp + period == cutoff &&
            candleRows.last.candle.sourceVolume == 8,
        'confirmed contiguous OHLCV must keep official support interval',
      );
      check(
        live.endpoint.path == '/ws/btcusdt@kline_${entry.key}' &&
            live.durationMs == period,
        'WS path and duration share REST definition',
      );
      check(
        !Preview34LivePair.supports(gold, entry.key),
        'forex/metals cannot use Binance',
      );
      result[entry.key] = {
        'durationMs': period,
        'alignedClosedRows': candleRows.length,
      };
    } finally {
      api.close();
    }
  }
  for (final interval in ['1w', '1M', '13h']) {
    check(
      !Preview34LivePair.supports(btc, interval),
      'do not infer calendar, unlisted or ambiguous Binance buckets',
    );
  }
  print(
    jsonEncode({
      'scope': 'local mock REST and WS routing only',
      'intervals': result,
    }),
  );
}
