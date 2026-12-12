import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_live_candles.dart';

const _symbol = TradeSymbol(
  'BTCUSDT',
  'Bitcoin',
  InstrumentKind.crypto,
  TradeSource.binance,
);
final _pair = Preview34LivePair(_symbol, '1m');
const _open = 600000;

MarketBar _bar(int stamp) =>
    MarketBar(stamp, const TradeCandle(2, 3, 1, 2, sourceVolume: 4));

String _tick(
  int open,
  int event, {
  bool finalBar = false,
  int n = 3,
  String code = 'BTCUSDT',
  String interval = '1m',
  String closePrice = '2',
}) =>
    jsonEncode({
      'e': 'kline',
      's': code,
      'E': event,
      'k': {
        's': code,
        'i': interval,
        't': open,
        'T': open + 59999,
        'n': n,
        'x': finalBar,
        'o': '2',
        'h': '3',
        'l': '1',
        'c': closePrice,
        'v': '4',
      },
    });

final class _Socket implements Preview34LiveSocket {
  final stream = StreamController<Object?>(sync: true);
  bool closed = false;
  @override
  Stream<Object?> get messages => stream.stream;
  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  test('SDK reconstructed empty fragment never denies the official upgrade',
      () {
    final expected =
        Uri.parse('https://stream.binance.com/ws/btcusdt@kline_5m');
    final reconstructed = Uri(
        scheme: 'https',
        host: expected.host,
        port: 443,
        path: expected.path,
        query: '',
        fragment: '');
    expect(permitsPreview34SpotUpgrade('GET', reconstructed, expected), isTrue);
    for (final bad in [
      expected.replace(scheme: 'http'),
      expected.replace(host: 'untrusted.example'),
      expected.replace(port: 9443),
      expected.replace(path: '/ws/ethusdt@kline_5m'),
      expected.replace(userInfo: 'other'),
      expected.replace(query: 'extra=1'),
      expected.replace(fragment: 'extra'),
    ]) {
      expect(permitsPreview34SpotUpgrade('GET', bad, expected), isFalse);
    }
    expect(permitsPreview34SpotUpgrade('POST', expected, expected), isFalse);
  });

  test('scope is fixed to official Binance Spot UTC, never forex', () {
    expect(_pair.endpoint,
        Uri.parse('wss://stream.binance.com:443/ws/btcusdt@kline_1m'));
    expect(Preview34LivePair(_symbol, '1D').wireInterval, '1d');
    expect(() => Preview34LivePair(_symbol, '1M'), throwsArgumentError);
    expect(
        () => Preview34LivePair(
              const TradeSymbol(
                  'XAUUSD', 'Gold', InstrumentKind.crypto, TradeSource.ctrader),
              '1m',
            ),
        throwsArgumentError);
  });

  test('forming quote and stale or foreign data never become historical bars',
      () {
    final ledger = Preview34LiveLedger(_pair, [_bar(_open - 60000)]);
    final partial =
        Preview34LiveTick.decode(_tick(_open, _open + 70), _pair, _open + 100)!;
    expect(ledger.add(partial), isTrue);
    expect(ledger.closed.single.timestamp, _open - 60000);
    expect(ledger.forming!.bar.timestamp, _open);
    expect(ledger.add(partial), isFalse);
    expect(
        Preview34LiveTick.decode(_tick(_open, _open + 70), _pair, _open + 5000),
        isNull);
    for (final bad in [
      _tick(_open, _open + 80, code: 'ETHUSDT'),
      _tick(_open, _open + 80, interval: '5m'),
      _tick(_open, _open + 80, closePrice: '4'),
      _tick(_open, _open + 80, finalBar: true),
      _tick(_open, _open + 2300),
    ]) {
      expect(() => Preview34LiveTick.decode(bad, _pair, _open + 100),
          throwsA(isA<Exception>()));
    }
    final backwards = Preview34LiveTick.decode(
        _tick(_open, _open + 90, n: 2), _pair, _open + 100)!;
    expect(ledger.add(backwards), isFalse);
    final missed = Preview34LiveTick.decode(
        _tick(_open + 60000, _open + 60100), _pair, _open + 60100)!;
    expect(() => ledger.add(missed), throwsFormatException);
    expect(ledger.closed.length, 1);
    final close = Preview34LiveTick.decode(
        _tick(_open, _open + 60000, finalBar: true), _pair, _open + 60000)!;
    expect(ledger.add(close), isTrue);
    expect(ledger.forming, isNull);
    expect(ledger.closed.last.timestamp, _open);
    expect(ledger.add(close), isFalse);
  });

  test('rolling closes never extend the existing 256-bar Preview window', () {
    const next = 60000 * 300;
    final ledger = Preview34LiveLedger(
      _pair,
      [for (var i = 256; i >= 1; i--) _bar(next - i * 60000)],
    );
    final close = Preview34LiveTick.decode(
      _tick(next, next + 60000, finalBar: true),
      _pair,
      next + 60000,
    )!;
    expect(ledger.add(close), isTrue);
    expect(ledger.closed.length, 256);
    expect(ledger.closed.first.timestamp, next - 255 * 60000);
    expect(ledger.closed.last.timestamp, next);
  });

  test('gap immediately clears quote, then reconnects against fresh snapshot',
      () async {
    final sockets = [_Socket(), _Socket()];
    var index = 0, captured = 0, now = _open + 100;
    final receipt = <Preview34LiveState>[];
    final newSocket = Completer<void>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      openSocket: (_) async => sockets[index++],
      loadSnapshot: () async {
        captured++;
        return [_bar(_open)];
      },
      report: (state) {
        receipt.add(state);
        if (index == 2 &&
            state.status == Preview34LiveStatus.awaitingTick &&
            !newSocket.isCompleted) {
          newSocket.complete();
        }
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      retry: const Duration(milliseconds: 1),
    );
    addTearDown(feed.stop);
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    sockets[0].stream.add(_tick(_open, _open + 70));
    expect(receipt.last.status, Preview34LiveStatus.fresh);
    expect(receipt.last.quote!.finalBar, isFalse);
    expect(receipt.last.closed, isNull);
    now = _open + 60100;
    sockets[0].stream.add(_tick(_open + 60000, now));
    expect(receipt.last.status, Preview34LiveStatus.stale);
    expect(receipt.last.quote, isNull);
    expect(sockets[0].closed, isTrue);
    await newSocket.future.timeout(const Duration(seconds: 1));
    sockets[1].stream.add(_tick(_open + 60000, now));
    expect(captured, 1);
    expect(receipt.last.status, Preview34LiveStatus.fresh);
    expect(receipt.last.recoveryMs, isNotNull);
    final count = receipt.length;
    feed.stop();
    sockets[1].stream.add(_tick(_open + 60000, now + 1, n: 4));
    expect(receipt.length, count);
  });

  test('silence revokes freshness without a new packet', () async {
    const now = _open + 100;
    final socket = _Socket();
    final becameStale = Completer<Preview34LiveState>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      openSocket: (_) async => socket,
      loadSnapshot: () async => [_bar(_open)],
      report: (state) {
        if (state.status == Preview34LiveStatus.stale)
          becameStale.complete(state);
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      expiry: const Duration(milliseconds: 20),
    );
    addTearDown(feed.stop);
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    socket.stream.add(_tick(_open, now));
    final state = await becameStale.future.timeout(const Duration(seconds: 1));
    expect(state.quote, isNull);
    expect(socket.closed, isTrue);
  });
}
