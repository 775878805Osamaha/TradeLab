import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';

const _step = 300000;
const _edge = 1800000000000;
const _btc = TradeSymbol(
  'BTCUSDT',
  'Bitcoin',
  InstrumentKind.crypto,
  TradeSource.binance,
);
const _eth = TradeSymbol(
  'ETHUSDT',
  'Ether',
  InstrumentKind.crypto,
  TradeSource.binance,
);
DateTime _clock([int stamp = _edge + 60000]) =>
    DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true);
DateTime _fixedClock() => _clock();
List<Object> _bar(int open, [int step = _step]) => [
      open,
      '1',
      '2',
      '0.75',
      '1.5',
      '0',
      open + step - 1,
      '0',
      0,
      '0',
      '0',
      '0',
    ];
Map<String, String> _date([int stamp = _edge + 60000]) =>
    {'date': HttpDate.format(_clock(stamp))};
http.Response _response(List<Object> rows, [int stamp = _edge + 60000]) =>
    http.Response(jsonEncode(rows), 200, headers: _date(stamp));

class _PendingClient extends http.BaseClient {
  final headers = <Completer<http.StreamedResponse>>[];
  final aborts = <int>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final index = headers.length;
    final completer = Completer<http.StreamedResponse>();
    headers.add(completer);
    unawaited(
      (request as http.AbortableRequest).abortTrigger!.then(
            (_) => aborts.add(index),
          ),
    );
    return completer.future;
  }
}

http.StreamedResponse _streamed() => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode([_bar(_edge - _step)]))),
      200,
      headers: _date(),
    );

void main() {
  test(
    'requests only the pinned last closed window on the existing official host',
    () async {
      final api = Preview34ClosedCandles(
        clock: _fixedClock,
        client: MockClient((request) async {
          expect(request.followRedirects, isFalse);
          expect(request.url.host, 'data-api.binance.vision');
          expect(request.url.path, '/api/v3/klines');
          expect(request.url.queryParameters, {
            'symbol': 'BTCUSDT',
            'interval': '5m',
            'limit': '256',
            'endTime': '${_edge - 1}',
          });
          return _response([_bar(_edge - 2 * _step), _bar(_edge - _step)]);
        }),
      );
      addTearDown(api.close);
      final fixture = await preview34LoadMarket(_btc, '5m', api);
      expect(fixture.symbol, 'BINANCE:BTCUSDT');
      expect(fixture.candles.last.closeUtcMs, _edge);
      expect(fixture.candles.last.candle.sourceVolume, 0);
    },
  );

  test('older pages pin an adjacent cutoff without expanding the request cap',
      () async {
    final calls = <int>[];
    final api = Preview34ClosedCandles(
      clock: _fixedClock,
      client: MockClient((request) async {
        expect(request.url.host, 'data-api.binance.vision');
        expect(request.followRedirects, isFalse);
        final end = int.parse(request.url.queryParameters['endTime']!);
        expect(request.url.queryParameters['limit'],
            end == _edge - 1 ? '256' : '128');
        calls.add(end);
        return _response([
          _bar(end + 1 - 2 * _step),
          _bar(end + 1 - _step),
        ]);
      }),
    );
    addTearDown(api.close);
    final latest = await api.load(_btc, '5m');
    final before = latest.first.timestamp;
    final older = await api.load(_btc, '5m', beforeUtcMs: before);
    final olderStill = await api.load(_btc, '5m', beforeUtcMs: older.first.timestamp);
    expect(calls, [_edge - 1, _edge - 2 * _step - 1, _edge - 4 * _step - 1]);
    expect(older.last.timestamp + _step, latest.first.timestamp);
    expect(olderStill.last.timestamp + _step, older.first.timestamp);
  });

  test('history requests still reject stale provider time and wrong horizons',
      () async {
    const before = _edge - 256 * _step;
    for (final response in [
      _response([_bar(before - _step)], before),
      _response([_bar(before)]),
      _response([_bar(before - 2 * _step)]),
      _response([_bar(before - 3 * _step), _bar(before - _step)]),
      _response(List.generate(129, (i) => _bar(before - (129 - i) * _step))),
    ]) {
      final api = Preview34ClosedCandles(
        clock: _fixedClock,
        client: MockClient((_) async => response),
      );
      try {
        await expectLater(
          api.load(_btc, '5m', beforeUtcMs: before),
          throwsFormatException,
        );
      } finally {
        api.close();
      }
    }
    final api = Preview34ClosedCandles(clock: _fixedClock, client: MockClient(
      (_) async => fail('Misaligned/present history cutoff sent a request'),
    ));
    addTearDown(api.close);
    for (final invalid in [0, before + 1, _edge, _edge + _step]) {
      await expectLater(api.load(_btc, '5m', beforeUtcMs: invalid),
          throwsFormatException);
    }
  });

  test('freshness rollover must not move an older historical cutoff', () async {
    var now = _edge + _step - 1;
    final cutoffs = <String?>[];
    const before = _edge - 2 * _step;
    final api = Preview34ClosedCandles(
      clock: () => _clock(now),
      client: MockClient((request) async {
        cutoffs.add(request.url.queryParameters['endTime']);
        now = _edge + _step;
        return _response([_bar(before - _step)], now);
      }),
    );
    addTearDown(api.close);
    final result = await api.load(_btc, '5m', beforeUtcMs: before);
    expect(result.single.timestamp, before - _step);
    expect(cutoffs, ['${before - 1}', '${before - 1}']);
  });

  test(
      'rejects stale/gapped/duplicate/developing/misaligned or malformed snapshots',
      () async {
    final latest = _bar(_edge - _step);
    final cases = <List<Object>>[
      [],
      [_bar(_edge - 2 * _step)], // Missing latest closed row.
      [_bar(_edge - 3 * _step), latest], // Interior gap.
      [latest, latest],
      [latest, _bar(_edge)], // Developing row.
      [_bar(_edge - 2 * _step + 1), latest],
      [latest.sublist(0, 7)],
      [
        [...latest.take(5), 'Infinity', ...latest.skip(6)],
      ],
      List.generate(257, (i) => _bar(_edge - (257 - i) * _step)),
    ];
    for (final rows in cases) {
      final api = Preview34ClosedCandles(
        clock: _fixedClock,
        client: MockClient((_) async => _response(rows)),
      );
      try {
        await expectLater(api.load(_btc, '5m'), throwsFormatException);
      } finally {
        api.close();
      }
    }
  });

  test('one same-route re-anchor crosses a verified 5m rollover', () async {
    var now = _edge + _step - 1;
    final cutoffs = <String?>[];
    final api = Preview34ClosedCandles(
      clock: () => _clock(now),
      client: MockClient((request) async {
        cutoffs.add(request.url.queryParameters['endTime']);
        expect(request.url.host, 'data-api.binance.vision');
        expect(request.followRedirects, isFalse);
        final row = cutoffs.length == 1 ? (_edge - _step) : _edge;
        now = _edge + _step;
        return _response([_bar(row)], now);
      }),
    );
    addTearDown(api.close);
    final fresh = await api.load(_btc, '5m');
    expect(fresh.single.timestamp, _edge);
    expect(cutoffs, ['${_edge - 1}', '${_edge + _step - 1}']);
  });

  test('a repeated rollover is not allowed a third request', () async {
    var now = _edge + _step - 1;
    var calls = 0;
    final api = Preview34ClosedCandles(
      clock: () => _clock(now),
      client: MockClient((_) async {
        calls++;
        now = _edge + calls * _step;
        return _response([_bar(_edge - _step)], now);
      }),
    );
    addTearDown(api.close);
    await expectLater(api.load(_btc, '5m'), throwsFormatException);
    expect(calls, 2);
  });

  test('a cache with an old Date on re-anchor cannot publish a snapshot',
      () async {
    var now = _edge + _step - 1;
    var calls = 0;
    final api = Preview34ClosedCandles(
      clock: () => _clock(now),
      client: MockClient((_) async {
        now = _edge + _step;
        final date = calls++ == 0 ? now : _edge;
        return _response([_bar(_edge - _step)], date);
      }),
    );
    addTearDown(api.close);
    await expectLater(api.load(_btc, '5m'), throwsFormatException);
    expect(calls, 2);
  });

  test('one timeout covers both attempts and cancels a hanging retry', () async {
    var now = _edge + _step - 1;
    final client = _PendingClient();
    final api = Preview34ClosedCandles(
      clock: () => _clock(now),
      client: client,
      timeout: const Duration(milliseconds: 35),
    );
    addTearDown(api.close);
    final operation = expectLater(api.load(_btc, '5m'),
        throwsA(isA<TimeoutException>()));
    now = _edge + _step;
    client.headers.first.complete(http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode([_bar(_edge - _step)]))),
      200,
      headers: _date(now),
    ));
    await operation;
    await Future<void>.delayed(Duration.zero);
    expect(client.headers, hasLength(2));
    expect(client.aborts, [0, 1]);
  });

  test('late transport is fenced following a symbol change', () async {
    final client = _PendingClient();
    final api = Preview34ClosedCandles(client: client, clock: _fixedClock);
    addTearDown(api.close);
    final pending = expectLater(api.load(_btc, '5m'), throwsStateError);
    final fresh = api.load(_eth, '5m');
    await pending;
    expect(client.aborts, [0]);
    client.headers[1].complete(_streamed());
    expect((await fresh).single.timestamp, _edge - _step);
    client.headers[0].complete(_streamed());
  });

  test('network deadline covers an unfinished body and sends abort', () async {
    final client = _PendingClient();
    final api = Preview34ClosedCandles(
      client: client,
      clock: _fixedClock,
      timeout: const Duration(milliseconds: 20),
    );
    addTearDown(api.close);
    final body = StreamController<List<int>>();
    final pending = expectLater(
      api.load(_btc, '5m'),
      throwsA(isA<TimeoutException>()),
    );
    client.headers[0]
        .complete(http.StreamedResponse(body.stream, 200, headers: _date()));
    await pending;
    await Future<void>.delayed(Duration.zero);
    expect(client.aborts, [0]);
    await body.close();
  });

  test('clock witness rejects a forming candle on an ahead phone', () async {
    for (final headers in [
      const <String, String>{},
      const {'date': 'malformed'},
      _date(_edge - 1),
    ]) {
      final api = Preview34ClosedCandles(
        clock: _fixedClock,
        client: MockClient((_) async => http.Response(
              jsonEncode([_bar(_edge - _step)]),
              200,
              headers: headers,
            )),
      );
      try {
        await expectLater(api.load(_btc, '5m'), throwsFormatException);
      } finally {
        api.close();
      }
    }
  });

  test('provider denial and redirect do not switch hosts or retry', () async {
    for (final status in [302, 401, 429, 451]) {
      var calls = 0;
      final api = Preview34ClosedCandles(
        clock: _fixedClock,
        client: MockClient((_) async {
          calls++;
          return http.Response(
            '',
            status,
            headers: {'location': 'https://example.test'},
          );
        }),
      );
      try {
        await expectLater(api.load(_btc, '5m'), throwsException);
        expect(calls, 1);
      } finally {
        api.close();
      }
    }
  });
}
