import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_tpo_rest.dart';

const start = 1764583200000;
const end = start + 3600000;
const metadata = {
  'symbols': [
    {
      'symbol': 'ETHUSDT',
      'status': 'TRADING',
      'isSpotTradingAllowed': true,
      'filters': [
        {'filterType': 'PRICE_FILTER', 'tickSize': '0.01000000'}
      ]
    },
  ],
};
const firstId = 4321;

Map<String, Object> _row(int i, int ms) => {
      'a': firstId + i,
      'f': 500000 + 3 * i,
      'l': 500002 + 3 * i,
      'p': i.isEven ? '2839.01' : '2839.99',
      'T': ms,
      'm': i.isEven,
    };

final _archive = [
  _row(-1, start - 900),
  _row(0, start - 1),
  for (var i = 1; i <= 2020; i++)
    _row(i, start + ((i - 1) * (end - start)) ~/ 2020),
  _row(2021, end),
];

http.Response _json(Object rows, [int status = 200]) =>
    http.Response(jsonEncode(rows), status);

Object _reply(http.Request request) {
  if (request.url.path.endsWith('exchangeInfo')) return metadata;
  final query = request.url.queryParameters;
  if (query.containsKey('fromId')) {
    final id = int.parse(query['fromId']!);
    return _archive
        .where((r) => (r['a'] as int) >= id)
        .take(int.parse(query['limit']!))
        .toList();
  }
  return query['limit'] == '1' ? [_archive.last] : _archive.take(2).toList();
}

Future<BinanceTpoRestReceipt> _load(
  http.Client client, {
  Future<void>? abort,
  int budget = 64,
  Duration timeout = const Duration(seconds: 90),
  DateTime Function()? clock,
}) =>
    BinanceTpoRest.load(
      symbol: 'ETHUSDT',
      startUtcMs: start,
      endUtcMs: end,
      blockMinutes: 30,
      rowTicks: 10,
      client: client,
      clock: clock ?? () => DateTime.fromMillisecondsSinceEpoch(end + 30000),
      abort: abort,
      requestBudget: budget,
      timeout: timeout,
    );

class _DirectClient extends http.BaseClient {
  _DirectClient(this.respond);
  final Future<http.Response> Function(http.BaseRequest) respond;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await respond(request);
    return http.StreamedResponse(
        Stream.value(response.bodyBytes), response.statusCode,
        headers: response.headers, contentLength: response.bodyBytes.length);
  }
}

void main() {
  test(
      'inclusive cursors and both bracketing anchors with ordered concurrent page validation',
      () async {
    final calls = <Uri>[];
    var active = 0, peak = 0;
    final client = MockClient((request) async {
      calls.add(request.url);
      expect(request.method, 'GET');
      expect(request.followRedirects, false);
      expect(request.url.host, 'api.binance.com');
      expect(request.url.queryParameters['symbol'], 'ETHUSDT');
      expect(request.headers.keys, isNot(contains('authorization')));
      final query = request.url.queryParameters;
      if (query.containsKey('fromId')) {
        expect(query.containsKey('startTime'), false);
        expect(query.containsKey('endTime'), false);
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration(
            milliseconds: query['fromId'] == '${firstId + 1}' ? 25 : 3));
        active--;
      }
      return _json(_reply(request));
    });
    final receipt = await _load(client);
    expect(receipt.requests, 6);
    expect(peak, 3);
    expect(calls[1].queryParameters['endTime'], '${start - 1}');
    expect(calls[2].queryParameters['startTime'], '$end');
    expect(calls.skip(3).map((u) => u.queryParameters['fromId']),
        ['${firstId + 1}', '${firstId + 1001}', '${firstId + 2001}']);
    expect(calls.last.queryParameters['limit'], '21');
    expect(receipt.window.source.first.aggregateId, firstId);
    expect(receipt.window.source.last.aggregateId, firstId + 2021);
    expect(receipt.profile.underlyingTrades, 2022 * 3);
    expect(receipt.profile.stamps.length, 4);
    expect(receipt.responseBytes, greaterThan(100000));
  });

  test('no page dispatch when budget or represented raw ID cap is exceeded',
      () async {
    var calls = 0;
    final limited = MockClient((request) async {
      calls++;
      return _json(_reply(request));
    });
    await expectLater(_load(limited, budget: 5), throwsFormatException);
    expect(calls, 3);
    var oversized = 0;
    final invalidRaw = MockClient((request) async {
      oversized++;
      if (request.url.queryParameters['limit'] == '1') {
        return _json([
          {..._archive.last, 'l': 600001}
        ]);
      }
      return _json(_reply(request));
    });
    await expectLater(_load(invalidRaw), throwsFormatException);
    expect(oversized, 3);
  });

  test(
      'changed aggregate, short response, nonmatching right witness are terminal',
      () async {
    for (final failure in [
      'moved first ID',
      'empty page',
      'changed endpoint'
    ]) {
      var later = 0;
      final client = MockClient((request) async {
        final query = request.url.queryParameters;
        if (query.containsKey('fromId')) {
          later++;
          final rows = (_reply(request) as List).cast<Map<String, Object>>();
          if (failure == 'moved first ID' &&
              query['fromId'] == '${firstId + 1001}') {
            return _json([
              {...rows.first, 'a': firstId + 1002},
              ...rows.skip(1)
            ]);
          }
          if (failure == 'empty page' &&
              query['fromId'] == '${firstId + 1001}') {
            return _json([]);
          }
          if (failure == 'changed endpoint' && query['limit'] == '21') {
            return _json([
              ...rows.take(rows.length - 1),
              {...rows.last, 'p': '2900.10'}
            ]);
          }
        }
        return _json(_reply(request));
      });
      await expectLater(_load(client), throwsFormatException, reason: failure);
      expect(later, lessThanOrEqualTo(4));
    }
  });

  test('future window, rate limit, and redirects fail fast without retries',
      () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return _json({'code': -1003}, 429);
    });
    await expectLater(
        _load(client,
            clock: () => DateTime.fromMillisecondsSinceEpoch(end - 1)),
        throwsFormatException);
    expect(calls, 0);
    await expectLater(_load(client), throwsFormatException);
    expect(calls, 1);
    final redirect = MockClient((request) async {
      calls++;
      return http.Response('', 302,
          headers: {'location': 'https://example.com'});
    });
    await expectLater(_load(redirect), throwsFormatException);
    expect(calls, 2);
  });

  test('body cap rejects oversized metadata before bootstrap', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(' ' * 65537, 200);
    });
    await expectLater(_load(client), throwsFormatException);
    expect(calls, 1);
  });

  test(
      'cancellation and deadline actively signal transport and prevent late dispatch',
      () async {
    for (final deadline in [false, true]) {
      final enter = Completer<void>(), cancel = Completer<void>();
      final reply = Completer<http.Response>();
      var reads = 0;
      http.AbortableRequest? pending;
      final client = _DirectClient((request) {
        reads++;
        pending = request as http.AbortableRequest;
        if (!enter.isCompleted) enter.complete();
        return reply.future;
      });
      final load = _load(client,
          abort: cancel.future,
          timeout: deadline
              ? const Duration(milliseconds: 30)
              : const Duration(seconds: 90));
      final failed = expectLater(
          load,
          throwsA(deadline
              ? isA<TimeoutException>()
              : isA<BinanceTpoRestRetired>()));
      await enter.future;
      if (!deadline) cancel.complete();
      await failed;
      await pending!.abortTrigger;
      reply.complete(_json(metadata));
      await Future<void>.delayed(Duration.zero);
      expect(reads, 1);
    }
  });
}
