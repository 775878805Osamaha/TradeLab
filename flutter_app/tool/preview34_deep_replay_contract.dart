// Isolated offline proof of the real Binance request construction;
// MockClient supplies bytes without any network or Android execution.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../lib/data/tradelab_data.dart';
import '../lib/engineering_preview/preview34_closed_candles.dart';
import '../lib/engineering_preview/preview34_deep_replay_driver.dart';

void check(bool value, String reason) {
  if (!value) throw StateError(reason);
}

Future<void> main() async {
  final clock = DateTime.utc(2026, 12, 13, 13, 42);
  final mainClose = DateTime.utc(2026, 12, 13, 13, 40).millisecondsSinceEpoch;
  const step = 300000;
  const pair = TradeSymbol(
    'BTCUSDT',
    'Bitcoin',
    InstrumentKind.crypto,
    TradeSource.binance,
  );
  final requests = <Uri>[];
  var futureResponse = false;
  final driver = Preview34BinanceDeepReplayDriver(
    symbol: pair,
    interval: '5m',
    admittedAt: clock,
    api: Preview34ClosedCandles(
      clock: () => clock,
      client: MockClient((request) async {
        requests.add(request.url);
        final end = int.parse(request.url.queryParameters['endTime']!);
        final open = end + 1 - (futureResponse ? 0 : step);
        return http.Response(
            jsonEncode([
              [
                open,
                '100',
                '103',
                '99',
                '102',
                '8',
                open + step - 1,
                '800',
                1,
                '1',
                '100',
                '0'
              ],
            ]),
            200,
            headers: {'date': HttpDate.format(clock)});
      }),
    ),
  );
  Future<void> deny(int close) async {
    try {
      await driver.read(close);
    } on FormatException {
      return;
    }
    throw StateError('A future or invalid page was admitted');
  }

  try {
    for (final point in [mainClose, mainClose - step, mainClose]) {
      final rows = await driver.read(point);
      check(rows.single.closeUtcMs == point, 'wrong exact closed prefix');
      final url = requests.last;
      check(
        url.host == 'api.binance.com' &&
            url.path == '/api/v3/klines' &&
            url.queryParameters['limit'] == '128' &&
            url.queryParameters['endTime'] == '${point - 1}',
        'transport did not pin causal boundary',
      );
    }
    await deny(mainClose + step);
    check(requests.length == 3, 'an unadmitted date triggered network');
    futureResponse = true;
    await deny(mainClose - step);
    check(requests.length == 4, 'no fallback/retry should expose future');
    stdout.writeln(
        'PASS: exact newest/older/revisit Binance close envelopes; future seek and reply rejected, no network');
  } finally {
    driver.close();
  }
}
