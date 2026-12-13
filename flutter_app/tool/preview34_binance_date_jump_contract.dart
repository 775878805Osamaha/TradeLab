/// Offline smoke of the real Preview REST request with a mock HTTP response.
/// Not evidence of Binance connectivity or native TradingView parity.
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/data/tradelab_data.dart';
import '../lib/engineering_preview/preview34_closed_candles.dart';
import '../lib/engineering_preview/preview34_history_target.dart';

void require(bool okay, String evidence) {
  if (!okay) throw StateError(evidence);
}

Future<void> main() async {
  const step = 300000;
  final now = DateTime.utc(2026, 12, 13, 13, 42);
  Preview34HistoryTarget? target(String value) =>
      Preview34HistoryTarget.parse(value, interval: '5m', nowUtc: now);

  require(target('2026-02-30') == null, 'reject normalized invalid date');
  require(target('2026-12-13 13:42') == null, 'reject current open candle');
  require(target('2026-12-14') == null, 'reject future date');
  require(target('1970-01-01') == null, 'reject pre-provider target');
  require(
      target('2026-12-13 12:17 UTC') == null, 'reject mixed timezone fields');

  final old = target('٢٠٢٦-١٢-١٣ ١٢:١٧')!;
  require(
      old.openUtcMs ==
          DateTime.utc(2026, 12, 13, 12, 15).millisecondsSinceEpoch,
      'local numerals are normalized into same containing UTC interval');
  final latest = target('2026-12-13 13:38')!;
  const pair = TradeSymbol(
      'BTCUSDT', 'Bitcoin', InstrumentKind.crypto, TradeSource.binance);
  const gold =
      TradeSymbol('XAUUSD', 'Gold', InstrumentKind.gold, TradeSource.ctrader);
  require(!preview34SupportsHistoryJump(gold, '5m'),
      'no inferred cTrader capability');

  var calls = 0;
  for (final selection in [old, latest]) {
    final api = Preview34ClosedCandles(
      clock: () => now,
      client: MockClient((request) async {
        calls++;
        final query = request.url.queryParameters;
        require(
            request.url.host == 'api.binance.com' &&
                request.url.path == '/api/v3/klines' &&
                !request.followRedirects &&
                query['symbol'] == 'BTCUSDT' &&
                query['interval'] == '5m' &&
                query['endTime'] == '${selection.closeUtcMs - 1}' &&
                query['limit'] == (identical(selection, old) ? '128' : '256'),
            'real REST route uses one pinned, capped request');
        List<Object> candle(int from) => [
              from,
              '100',
              '103',
              '99',
              '102',
              '8',
              from + step - 1,
              '799',
              3,
              '4',
              '401',
              '0',
            ];
        return http.Response(
            jsonEncode([
              candle(selection.openUtcMs - step),
              candle(selection.openUtcMs),
            ]),
            200,
            headers: {'date': HttpDate.format(now)});
      }),
    );
    try {
      final rows = await loadPreview34DateJumpRows(pair, '5m', api, selection,
          nowUtc: now);
      require(rows.length == 2 && rows.last.timestamp == selection.openUtcMs,
          'target candle must end the visible confirmed window');
      try {
        await loadPreview34DateJumpRows(gold, '5m', api, selection,
            nowUtc: now);
        throw StateError('wrong provider reached loader');
      } on FormatException {
        // Gold does not go to Binance, and no guessed cTrader is invoked.
      }
    } finally {
      api.close();
    }
  }
  require(
      calls == 2, 'no intermediate requests or call for unsupported provider');
  print(jsonEncode({
    'scope': 'mock HTTPS against real date-jump transport and decoder',
    'pinnedRequests': calls,
    'olderPageCap': 128,
    'latestPageCap': 256,
    'strictUtcInput': true,
    'neverDispatchedGold': true,
  }));
}
