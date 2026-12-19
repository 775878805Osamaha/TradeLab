import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tradelab_flutter/data/market_api.dart';

final _now = DateTime.utc(2025, 1, 1, 12);
const _book =
    '{"symbol":"BTCUSDT","bidPrice":"100","askPrice":"101","bidQty":"3","askQty":"4"}';

class _Client extends http.BaseClient {
  final requests = <http.AbortableRequest>[];
  late Future<http.StreamedResponse> Function(int index) replies;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final actual = request as http.AbortableRequest;
    requests.add(actual);
    expect(actual.url.host, 'data-api.binance.vision');
    expect(actual.url.path, '/api/v3/ticker/bookTicker');
    expect(actual.url.queryParameters, {'symbol': 'BTCUSDT'});
    expect(actual.method, 'GET');
    expect(actual.followRedirects, isFalse);
    expect(actual.headers.containsKey('Authorization'), isFalse);
    return replies(requests.length);
  }
}

http.StreamedResponse _response({
  int status = 200,
  DateTime? at,
  Stream<List<int>>? body,
}) => http.StreamedResponse(
  body ?? Stream.value(_book.codeUnits),
  status,
  headers: {'date': HttpDate.format(at ?? _now)},
);

void main() {
  final clock = () => _now.millisecondsSinceEpoch;
  test('one end-to-end header/body deadline; renew on same endpoint only', () {
    fakeAsync((time) {
      final client = _Client();
      final body = StreamController<List<int>>();
      final first = Completer<http.StreamedResponse>();
      client.replies = (i) async => i == 1 ? first.future : _response();
      final api = MarketApi(client: client);
      MarketQuote? quote;
      unawaited(
        api
            .binanceDeskQuote('BTCUSDT', clock: clock)
            .then((value) => quote = value),
      );
      var aborted = false;
      unawaited(
        client.requests.single.abortTrigger!.then((_) => aborted = true),
      );
      time.elapse(const Duration(milliseconds: 3900));
      first.complete(_response(body: body.stream));
      time.flushMicrotasks();
      time.elapse(const Duration(milliseconds: 101));
      expect(
        aborted,
        isTrue,
        reason: 'late headers do not buy another deadline',
      );
      expect(client.requests, hasLength(1));
      time.elapse(const Duration(milliseconds: 300));
      expect(client.requests, hasLength(2));
      expect(quote?.bid, 100);
      body.add(_book.replaceFirst('"100"', '"88"').codeUnits);
      unawaited(body.close());
      time.flushMicrotasks();
      expect(
        quote?.bid,
        100,
        reason: 'aborted body cannot replace fresh recovery',
      );
      api.close();
    });
  });

  test('only one retry; 503→503 is a typed unavailable quote', () {
    fakeAsync((time) {
      final client = _Client()..replies = (_) async => _response(status: 503);
      final api = MarketApi(client: client);
      Object? error;
      unawaited(
        api
            .binanceDeskQuote('BTCUSDT', clock: clock)
            .then<void>(
              (_) => fail('a 503 cannot produce a quote'),
              onError: (Object value) => error = value,
            ),
      );
      time.elapse(const Duration(seconds: 30));
      expect(client.requests, hasLength(2));
      expect(error, isA<MarketDataException>());
      api.close();
    });
  });

  test(
    'a retry must itself pass freshness checks; no stale cache fallback',
    () {
      fakeAsync((time) {
        final client = _Client()
          ..replies = (i) async => i == 1
              ? _response(status: 502)
              : _response(at: _now.subtract(const Duration(seconds: 31)));
        final api = MarketApi(client: client);
        Object? error;
        unawaited(
          api
              .binanceDeskQuote('BTCUSDT', clock: clock)
              .then<void>(
                (_) => fail('A stale book cannot be recovered as live'),
                onError: (Object value) => error = value,
              ),
        );
        time.elapse(const Duration(seconds: 30));
        expect(client.requests, hasLength(2));
        expect(error, isA<MarketDataException>());
        api.close();
      });
    },
  );

  for (final status in [301, 403, 418, 429, 451]) {
    test('HTTP $status never triggers recovery or redirection', () async {
      final client = _Client()
        ..replies = (_) async => _response(status: status);
      final api = MarketApi(client: client);
      addTearDown(api.close);
      await expectLater(
        api.binanceDeskQuote('BTCUSDT', clock: clock),
        throwsA(isA<MarketDataException>()),
      );
      expect(client.requests, hasLength(1));
    });
  }
}
