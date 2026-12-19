import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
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
  String openPrice = '2',
  String highPrice = '3',
  String lowPrice = '1',
  String volume = '4',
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
        'o': openPrice,
        'h': highPrice,
        'l': lowPrice,
        'c': closePrice,
        'v': volume,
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
        Uri.parse('https://data-stream.binance.vision/ws/btcusdt@kline_5m');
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
        Uri.parse('wss://data-stream.binance.vision:443/ws/btcusdt@kline_1m'));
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

  test('equal trade counts cannot revise candle geometry or volume', () {
    for (final isFinal in [false, true]) {
      final ledger = Preview34LiveLedger(_pair, [_bar(_open - 60000)]);
      final first = Preview34LiveTick.decode(
        _tick(_open, _open + 80), _pair, _open + 80,
      )!;
      expect(ledger.add(first), isTrue);
      final event = isFinal ? _open + 60000 : _open + 90;
      final changed = Preview34LiveTick.decode(
        _tick(_open, event, finalBar: isFinal, closePrice: '2.5', volume: '5'),
        _pair, event,
      )!;
      expect(() => ledger.add(changed), throwsFormatException);
      expect(ledger.forming, same(first));
      expect(ledger.closed.single.timestamp, _open - 60000);
      final unchanged = Preview34LiveTick.decode(
        _tick(_open, event, finalBar: isFinal), _pair, event,
      )!;
      expect(ledger.add(unchanged), isTrue);
    }
  });

  test('a phase change cannot rewind the socket provider clock', () {
    final ledger = Preview34LiveLedger(_pair, [_bar(_open - 60000)]);
    const event = _open + 60500;
    expect(ledger.add(Preview34LiveTick.decode(
      _tick(_open, event, finalBar: true), _pair, event,
    )!), isTrue);
    expect(ledger.add(Preview34LiveTick.decode(
      _tick(_open + 60000, event - 200), _pair, event,
    )!), isFalse);
    expect(ledger.forming, isNull);
    expect(ledger.add(Preview34LiveTick.decode(
      _tick(_open + 60000, event + 100), _pair, event + 100,
    )!), isTrue);
  });

  test('short reconnect window preserves bounded contiguous confirmed history', () {
    fakeAsync((async) {
      const span = 60000;
      const base = span * 300;
      for (final missingIntervals in [0, 1, 2]) {
        final initial = [for (var i = 0; i < 256; i++) _bar(base + i * span)];
        final firstOpen = initial.last.timestamp + missingIntervals * span;
        final newer = [_bar(firstOpen), _bar(firstOpen + span)];
        final events = <Preview34LiveState>[];
        final sockets = [_Socket(), _Socket()];
        var opens = 0;
        final feed = Preview34LiveCandles(
          pair: _pair,
          loadSnapshot: () async => newer,
          openSocket: (_) async => sockets[opens++],
          retry: const Duration(milliseconds: 1),
          report: events.add,
        );
        feed.start(verifiedClosed: initial);
        async.flushMicrotasks();
        expect(events.last.closed, hasLength(256));
        sockets.first.stream.addError(StateError('disconnect'));
        expect(events.last.status, Preview34LiveStatus.stale);
        async.elapse(const Duration(milliseconds: 1));
        expect(events.last.status, Preview34LiveStatus.awaitingTick);
        final closed = events.last.closed!;
        expect(closed, hasLength(missingIntervals == 2 ? 2 : 256));
        expect(closed.last, same(newer.last));
        expect(closed.first.timestamp, missingIntervals == 2
          ? firstOpen : newer.last.timestamp - 255 * span);
        expect(events.last.quote, isNull);
        feed.stop();
        for (final socket in sockets) {
          unawaited(socket.stream.close());
        }
      }
    });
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

  test('REST overlap checks only confirmed socket closes retained in the window',
      () {
    const interval = 60000;
    final ledger = Preview34LiveLedger(_pair, [_bar(_open), _bar(_open + interval)]);
    Preview34LiveTick make(int t, {bool finalBar = true, double close = 2}) =>
        Preview34LiveTick(
          MarketBar(t, TradeCandle(2, 3, 1, close, sourceVolume: 4)),
          t + interval - 1, 3, finalBar,
        );
    expect(ledger.add(make(_open - interval, close: 2.5)), isFalse);
    expect(ledger.add(make(_open + interval, finalBar: false, close: 2.5)), isFalse);
    expect(ledger.add(make(_open)), isFalse);
    expect(() => ledger.add(make(_open, close: 2.5)), throwsFormatException);
    expect(ledger.closed.map((bar) => bar.candle.close), [2, 2]);
    expect(ledger.forming, isNull);
  });

  test('a fresh contradictory WS final retires the quote before REST resync',
      () async {
    const interval = 60000;
    final sockets = [_Socket(), _Socket()];
    final snapshot = [_bar(_open - interval), _bar(_open)];
    var now = _open + interval;
    var opened = 0, loads = 0;
    final states = <Preview34LiveState>[];
    final rejoined = Completer<void>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      loadSnapshot: () async {
        loads++;
        return snapshot;
      },
      openSocket: (_) async => sockets[opened++],
      report: (state) {
        states.add(state);
        if (opened == 2 &&
            state.status == Preview34LiveStatus.awaitingTick &&
            !rejoined.isCompleted) {
          rejoined.complete();
        }
      },
      retry: const Duration(milliseconds: 1),
    );
    addTearDown(() {
      feed.stop();
      for (final socket in sockets) { unawaited(socket.stream.close()); }
    });
    feed.start(verifiedClosed: snapshot);
    await Future<void>.delayed(Duration.zero);
    sockets.first.stream.add(_tick(_open + interval, now));
    expect(states.last.status, Preview34LiveStatus.fresh);
    // Exact overlap is neither republished nor counted as a quote.
    final count = states.length;
    sockets.first.stream.add(_tick(_open, now, finalBar: true));
    expect(states.length, count);
    sockets.first.stream.add(_tick(_open, now, finalBar: true, volume: '5'));
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(states.last.quote, isNull);
    expect(states.last.closed, isNull);
    expect(sockets.first.closed, isTrue);
    await rejoined.future.timeout(const Duration(seconds: 1));
    expect(loads, 1);
    expect(states.last.closed!.last.candle.sourceVolume, 4);
    now++;
    sockets.last.stream.add(_tick(_open + interval, now));
    expect(states.last.status, Preview34LiveStatus.fresh);
    expect(states.last.recoveryMs, isNotNull);
  });

  test('final trade-count rewind retires quote before independently reloading',
      () async {
    const interval = 60000;
    final sockets = [_Socket(), _Socket()];
    final initial = [_bar(_open - interval)];
    var now = _open + interval - 2;
    var opened = 0, loads = 0;
    final states = <Preview34LiveState>[];
    final rejoined = Completer<void>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      loadSnapshot: () async {
        loads++;
        return [_bar(_open)];
      },
      openSocket: (_) async => sockets[opened++],
      report: (state) {
        states.add(state);
        if (opened == 2 &&
            state.status == Preview34LiveStatus.awaitingTick &&
            !rejoined.isCompleted) {
          rejoined.complete();
        }
      },
      retry: const Duration(milliseconds: 1),
    );
    addTearDown(() {
      feed.stop();
      for (final socket in sockets) {
        unawaited(socket.stream.close());
      }
    });
    feed.start(verifiedClosed: initial);
    await Future<void>.delayed(Duration.zero);
    sockets.first.stream.add(_tick(_open, now, n: 8));
    expect(states.last.status, Preview34LiveStatus.fresh);
    // An old forming fragment is ignored; the new final is a contradiction.
    final count = states.length;
    sockets.first.stream.add(_tick(_open, now - 1, n: 7));
    expect(states.length, count);
    now = _open + interval;
    sockets.first.stream.add(_tick(_open, now, n: 7, finalBar: true));
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(states.last.quote, isNull);
    expect(states.last.closed, isNull);
    expect(sockets.first.closed, isTrue);
    await rejoined.future.timeout(const Duration(seconds: 1));
    expect(loads, 1);
    // Contiguous verified history is retained; the conflicting final is
    // replaced only by the independently recovered snapshot.
    expect(states.last.closed!.map((bar) => bar.timestamp).toList(),
        [_open - interval, _open]);
    expect(states.last.quote, isNull);
    now++;
    sockets.last.stream.add(_tick(_open + interval, now));
    expect(states.last.status, Preview34LiveStatus.fresh);
    expect(states.last.recoveryMs, isNotNull);
  });

  test(
      'overlaps verified REST and WebSocket, discarding pre-verification ticks',
      () {
    fakeAsync((zone) {
      final socket = _Socket();
      final snapshot = Completer<List<MarketBar>>();
      final states = <Preview34LiveState>[];
      var upgrades = 0;
      final feed = Preview34LiveCandles(
        pair: _pair,
        loadSnapshot: () => snapshot.future,
        openSocket: (_) async {
          upgrades++;
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          return socket;
        },
        clock: () => DateTime.fromMillisecondsSinceEpoch(_open + 100),
        report: states.add,
      );
      feed.start();
      zone.elapse(const Duration(milliseconds: 1200));
      expect(upgrades, 1, reason: 'Upgrade must overlap the held snapshot');
      expect(socket.stream.hasListener, isTrue);
      socket.stream.add(_tick(_open, _open + 98, volume: '3'));
      socket.stream.add('not a valid Binance envelope');
      expect(states.map((s) => s.status), [Preview34LiveStatus.syncing]);

      zone.elapse(const Duration(milliseconds: 400));
      snapshot.complete([_bar(_open - 60000)]);
      zone.flushMicrotasks();
      expect(states.last.status, Preview34LiveStatus.awaitingTick);
      expect(states.last.quote, isNull);
      socket.stream.add(_tick(_open, _open + 99));
      expect(states.last.status, Preview34LiveStatus.fresh);
      expect(states.last.quote!.bar.candle.sourceVolume, 4);
      expect(states.where((s) => s.quote != null), hasLength(1));
      feed.stop();
      zone.flushMicrotasks();
      expect(socket.closed, isTrue);
      unawaited(socket.stream.close());
    });
  });

  test('upgrade failure cancels pending REST without publishing its late close',
      () {
    fakeAsync((zone) {
      final snapshot = Completer<List<MarketBar>>();
      final socket = Completer<Preview34LiveSocket>();
      final states = <Preview34LiveState>[];
      var cancellations = 0;
      final feed = Preview34LiveCandles(
        pair: _pair,
        loadSnapshot: () => snapshot.future,
        cancelSnapshot: () => cancellations++,
        openSocket: (_) => socket.future,
        report: states.add,
      );
      feed.start();
      socket.completeError(StateError('injected upgrade failure'));
      zone.flushMicrotasks();
      expect(cancellations, 1);
      expect(states.last.status, Preview34LiveStatus.stale);
      snapshot.complete([_bar(_open)]);
      zone.flushMicrotasks();
      expect(states.every((s) => s.closed == null && s.quote == null), isTrue);
      expect(states.map((s) => s.status),
          [Preview34LiveStatus.syncing, Preview34LiveStatus.stale]);
      feed.stop();
    });
  });

  test('stalled snapshot has one hard deadline and late success is fenced',
      () async {
    final held = Completer<List<MarketBar>>();
    final stale = Completer<void>();
    final firstJoin = Completer<void>();
    final sockets = [_Socket(), _Socket()];
    final states = <Preview34LiveState>[];
    var loads = 0, aborts = 0, opens = 0;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () =>
          ++loads == 1 ? held.future : Future.value([_bar(_open)]),
      cancelSnapshot: () => aborts++,
      openSocket: (_) async {
        return sockets[opens++];
      },
      report: (state) {
        states.add(state);
        if (state.status == Preview34LiveStatus.stale && !stale.isCompleted) {
          stale.complete();
        }
        if (state.status == Preview34LiveStatus.awaitingTick &&
            !firstJoin.isCompleted) {
          firstJoin.complete();
        }
      },
      joinDeadline: const Duration(milliseconds: 35),
      retry: const Duration(milliseconds: 1),
    );
    addTearDown(() {
      feed.stop();
      for (final socket in sockets) {
        unawaited(socket.stream.close());
      }
    });
    feed.start();
    await stale.future.timeout(const Duration(seconds: 1));
    expect(aborts, 1);
    await firstJoin.future.timeout(const Duration(seconds: 1));
    expect(loads, 2);
    expect(opens, 2);
    expect(sockets.first.closed, isTrue);
    expect(sockets.last.closed, isFalse);
    final statesBeforeLate = states.length;
    held.complete([_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    expect(states.length, statesBeforeLate);
    expect(states.last.closed!.single.timestamp, _open);
    expect(states.last.quote, isNull);
  });

  test('stalled socket cannot publish after retry and is closed when it arrives',
      () async {
    final held = Completer<Preview34LiveSocket>();
    final abandoned = _Socket(), current = _Socket();
    final joined = Completer<void>();
    final states = <Preview34LiveState>[];
    var loads = 0, opens = 0, aborts = 0;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () async {
        loads++;
        return [_bar(_open)];
      },
      cancelSnapshot: () => aborts++,
      openSocket: (_) => ++opens == 1 ? held.future : Future.value(current),
      report: (state) {
        states.add(state);
        if (state.status == Preview34LiveStatus.awaitingTick &&
            !joined.isCompleted) {
          joined.complete();
        }
      },
      joinDeadline: const Duration(milliseconds: 35),
      retry: const Duration(milliseconds: 1),
    );
    addTearDown(() {
      feed.stop();
      unawaited(abandoned.stream.close());
      unawaited(current.stream.close());
    });
    feed.start();
    await joined.future.timeout(const Duration(seconds: 1));
    expect(aborts, 1);
    expect(loads, 2);
    expect(opens, 2);
    expect(states.where((s) => s.status == Preview34LiveStatus.stale), hasLength(1));
    final statesBeforeLate = states.length;
    held.complete(abandoned);
    await Future<void>.delayed(Duration.zero);
    expect(abandoned.closed, isTrue);
    expect(current.closed, isFalse);
    expect(states.length, statesBeforeLate);
    expect(states.last.quote, isNull);
  });

  test('short-lived fresh sockets cannot reset reconnect backoff', () {
    fakeAsync((zone) {
      final sockets = List.generate(5, (_) => _Socket());
      final states = <Preview34LiveState>[];
      final snapshot = [_bar(_open - 60000)];
      var now = _open, opened = 0, loads = 0, trades = 0;
      final feed = Preview34LiveCandles(
        pair: _pair,
        clock: () => DateTime.fromMillisecondsSinceEpoch(now),
        loadSnapshot: () async {
          loads++;
          return snapshot;
        },
        openSocket: (_) async => sockets[opened++],
        report: states.add,
      );
      void advance(Duration elapsed) {
        now += elapsed.inMilliseconds;
        zone.elapse(elapsed);
      }

      void tick() {
        sockets[opened - 1].stream.add(_tick(_open, now, n: ++trades));
        expect(states.last.status, Preview34LiveStatus.fresh);
        expect(states.last.quote, isNotNull);
      }

      void fail() {
        sockets[opened - 1].stream.addError(StateError('injected disconnect'));
        expect(states.last.status, Preview34LiveStatus.stale);
        expect(states.last.quote, isNull);
        expect(sockets[opened - 1].closed, isTrue);
      }

      try {
        feed.start(verifiedClosed: snapshot);
        zone.flushMicrotasks();
        expect(opened, 1);
        tick();
        fail();
        advance(const Duration(seconds: 1));
        expect(opened, 2);
        tick();
        fail();
        advance(const Duration(seconds: 1));
        expect(opened, 2);
        advance(const Duration(seconds: 1));
        expect(opened, 3);
        tick();
        fail();
        advance(const Duration(seconds: 2));
        expect(opened, 3);
        advance(const Duration(seconds: 2));
        expect(opened, 4);
        tick();
        // A sustained series of accepted fresh packets opens a full healthy
        // window. A stale timer from a retired socket must not do so earlier.
        for (var i = 0; i < 6; i++) {
          advance(const Duration(milliseconds: 800));
          tick();
        }
        fail();
        advance(const Duration(seconds: 1));
        expect(opened, 5);
        expect(loads, 4);
        expect(states.last.status, Preview34LiveStatus.awaitingTick);
        expect(states.last.quote, isNull);
      } finally {
        feed.stop();
        for (final socket in sockets) {
          unawaited(socket.stream.close());
        }
        zone.flushMicrotasks();
      }
    });
  });

  test('first-tick one-close gap reanchors without reopening or replaying quotes',
      () async {
    final socket = _Socket();
    final pending = Completer<List<MarketBar>>();
    final states = <Preview34LiveState>[];
    var opened = 0, reads = 0, now = _open + 60100;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () {
        reads++;
        return pending.future;
      },
      openSocket: (_) async {
        opened++;
        return socket;
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      report: states.add,
    );
    addTearDown(() {
      feed.stop();
      unawaited(socket.stream.close());
    });
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    expect(states.last.status, Preview34LiveStatus.awaitingTick);
    socket.stream.add(_tick(_open + 60000, now));
    expect(reads, 1);
    final stateCount = states.length;
    socket.stream.add(_tick(_open + 60000, now, n: 4));
    expect(states.length, stateCount);
    expect(states.every((state) => state.quote == null), isTrue);
    pending.complete([_bar(_open - 60000), _bar(_open)]);
    await Future<void>.delayed(Duration.zero);
    expect(states.last.status, Preview34LiveStatus.awaitingTick);
    expect(states.last.closed!.last.timestamp, _open);
    expect(states.last.quote, isNull);
    expect(socket.closed, isFalse);
    now++;
    socket.stream.add(_tick(_open + 60000, now, n: 5));
    expect(states.last.status, Preview34LiveStatus.fresh);
    expect(states.last.quote!.trades, 5);
    expect(opened, 1);
    expect(reads, 1);
  });

  test('contradictory bridged close never publishes and retires the socket',
      () async {
    final socket = _Socket();
    final states = <Preview34LiveState>[];
    const now = _open + 60100;
    var reads = 0;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () async {
        reads++;
        return [
          const MarketBar(
            _open - 60000, TradeCandle(2, 3, 1, 2.5, sourceVolume: 4),
          ),
          _bar(_open),
        ];
      },
      openSocket: (_) async => socket,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      report: states.add,
    );
    addTearDown(() {
      feed.stop();
      unawaited(socket.stream.close());
    });
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    socket.stream.add(_tick(_open + 60000, now));
    await Future<void>.delayed(Duration.zero);
    expect(reads, 1);
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(states.last.quote, isNull);
    expect(states.last.closed, isNull);
    expect(socket.closed, isTrue);
  });

  test('pausing a one-close re-anchor aborts and fences its late REST completion',
      () async {
    final socket = _Socket();
    final pending = Completer<List<MarketBar>>();
    final states = <Preview34LiveState>[];
    const now = _open + 60100;
    var reads = 0, cancels = 0;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () {
        reads++;
        return pending.future;
      },
      cancelSnapshot: () => cancels++,
      openSocket: (_) async => socket,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      report: states.add,
    );
    addTearDown(() {
      feed.stop();
      unawaited(socket.stream.close());
    });
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    socket.stream.add(_tick(_open + 60000, now));
    expect(reads, 1);
    final count = states.length;
    feed.pause();
    expect(cancels, 1);
    expect(socket.closed, isTrue);
    pending.complete([_bar(_open - 60000), _bar(_open)]);
    await Future<void>.delayed(Duration.zero);
    expect(states.length, count);
    expect(states.every((state) => state.quote == null), isTrue);
  });

  test('one missed live close recovers in place; second gap retires transport',
      () async {
    final socket = _Socket();
    final pending = Completer<List<MarketBar>>();
    final states = <Preview34LiveState>[];
    var now = _open + 59980, reads = 0, upgrades = 0;
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () {
        reads++;
        return pending.future;
      },
      openSocket: (_) async {
        upgrades++;
        return socket;
      },
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      report: states.add,
    );
    addTearDown(() {
      feed.stop();
      unawaited(socket.stream.close());
    });
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    socket.stream.add(_tick(_open, now));
    expect(states.last.status, Preview34LiveStatus.fresh);
    now = _open + 60010;
    socket.stream.add(_tick(_open + 60000, now));
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(states.last.quote, isNull);
    expect(states.last.closed, isNull);
    expect(socket.closed, isFalse);
    final triggerTime = now;
    socket.stream.add(_tick(_open + 60000, triggerTime + 1, n: 10));
    now += 50;
    pending.complete([_bar(_open)]);
    await Future<void>.delayed(Duration.zero);
    expect(upgrades, 1, reason: 'REST repairs the gap without repeating WSS');
    expect(reads, 1);
    expect(states.last.status, Preview34LiveStatus.awaitingTick);
    expect(states.last.closed!.map((bar) => bar.timestamp),
        [_open - 60000, _open]);
    expect(states.last.quote, isNull, reason: 'Never replay a pending tick');
    // Re-delivery after REST is insufficient: this event predates the proof.
    socket.stream.add(_tick(_open + 60000, triggerTime + 1, n: 10));
    expect(states.last.status, Preview34LiveStatus.awaitingTick);
    now++;
    socket.stream.add(_tick(_open + 60000, now, n: 4));
    expect(states.last.status, Preview34LiveStatus.fresh);
    expect(states.last.quote!.trades, 4);
    expect(states.last.recoveryMs, isNotNull);

    now = _open + 119980;
    socket.stream.add(_tick(_open + 60000, now, n: 5));
    expect(states.last.status, Preview34LiveStatus.fresh);
    now = _open + 120020;
    socket.stream.add(_tick(_open + 120000, now));
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(states.last.quote, isNull);
    expect(socket.closed, isTrue);
    expect(reads, 1, reason: 'At most one in-place repair per socket');
  });

  test('live gap repair rejects REST that contradicts cumulative evidence',
      () async {
    final socket = _Socket();
    var now = _open + 59980, reads = 0;
    final states = <Preview34LiveState>[];
    final feed = Preview34LiveCandles(
      pair: _pair,
      loadSnapshot: () async {
        reads++;
        return [_bar(_open)];
      },
      openSocket: (_) async => socket,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      report: states.add,
    );
    addTearDown(() {
      feed.stop();
      unawaited(socket.stream.close());
    });
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    socket.stream.add(_tick(_open, now, volume: '9'));
    expect(states.last.status, Preview34LiveStatus.fresh);
    final edge = states.length;
    now = _open + 60010;
    socket.stream.add(_tick(_open + 60000, now));
    await Future<void>.delayed(Duration.zero);
    expect(reads, 1);
    expect(states.last.status, Preview34LiveStatus.stale);
    expect(socket.closed, isTrue);
    expect(states.skip(edge).every((s) => s.quote == null && s.closed == null),
        isTrue);
  });

  test('live gap repair cancels a hung REST request at its short budget',
      () {
    fakeAsync((zone) {
      final socket = _Socket();
      final pending = Completer<List<MarketBar>>();
      final states = <Preview34LiveState>[];
      var now = _open + 59980, cancels = 0;
      final feed = Preview34LiveCandles(
        pair: _pair,
        loadSnapshot: () => pending.future,
        cancelSnapshot: () => cancels++,
        openSocket: (_) async => socket,
        clock: () => DateTime.fromMillisecondsSinceEpoch(now),
        report: states.add,
        expiry: const Duration(milliseconds: 100),
      );
      feed.start(verifiedClosed: [_bar(_open - 60000)]);
      zone.flushMicrotasks();
      socket.stream.add(_tick(_open, now));
      expect(states.last.status, Preview34LiveStatus.fresh);
      now = _open + 60010;
      socket.stream.add(_tick(_open + 60000, now));
      expect(states.last.status, Preview34LiveStatus.stale);
      expect(socket.closed, isFalse);

      zone.elapse(const Duration(milliseconds: 101));
      expect(cancels, 1);
      expect(socket.closed, isTrue);
      final edge = states.length;
      pending.complete([_bar(_open)]);
      zone.flushMicrotasks();
      expect(states.length, edge, reason: 'Timed-out REST is generation-fenced');
      feed.stop();
      unawaited(socket.stream.close());
      zone.flushMicrotasks();
    });
  });

  test('multi-close gap immediately clears quote, then reconnects against fresh snapshot',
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
        return [_bar(_open + 60000)];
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
    now = _open + 120100;
    sockets[0].stream.add(_tick(_open + 120000, now));
    expect(receipt.last.status, Preview34LiveStatus.stale);
    expect(receipt.last.quote, isNull);
    expect(sockets[0].closed, isTrue);
    await newSocket.future.timeout(const Duration(seconds: 1));
    sockets[1].stream.add(_tick(_open + 120000, now));
    expect(captured, 1);
    expect(receipt.last.status, Preview34LiveStatus.fresh);
    expect(receipt.last.recoveryMs, isNotNull);
    final count = receipt.length;
    feed.stop();
    sockets[1].stream.add(_tick(_open + 120000, now + 1, n: 4));
    expect(receipt.length, count);
  });

  test('resume uses saved confirmed history but retires the old quote',
      () async {
    final first = _Socket();
    final resumed = _Socket();
    final sockets = [first, _Socket(), resumed];
    const interval = 60000;
    final initial = [_bar(_open - interval)];
    var now = _open + interval - 1;
    var loads = 0, upgrades = 0, cancellations = 0;
    final events = <Preview34LiveState>[];
    final joined = Completer<void>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      loadSnapshot: () async =>
          ++loads == 1 ? initial : [_bar(_open - interval), _bar(_open)],
      cancelSnapshot: () => cancellations++,
      openSocket: (_) async => sockets[upgrades++],
      retry: const Duration(milliseconds: 1),
      report: (state) {
        events.add(state);
        if (upgrades == 3 &&
            state.status == Preview34LiveStatus.awaitingTick &&
            !joined.isCompleted) {
          joined.complete();
        }
      },
    );
    addTearDown(() async {
      feed.stop();
      for (final socket in sockets) {
        if (socket.stream.hasListener)
          await socket.stream.close();
        else
          unawaited(socket.stream.close());
      }
    });
    feed.start(verifiedClosed: initial);
    await Future<void>.delayed(Duration.zero);
    first.stream.add(_tick(_open, now, finalBar: true));
    expect(events.last.closed!.last.timestamp, _open);
    final edge = events.length;
    feed.pause();
    expect(first.closed, isTrue);
    expect(cancellations, 1);
    first.stream.add(_tick(_open, now, n: 4));
    expect(events.length, edge, reason: 'The old socket cannot report.');
    feed.start();
    await joined.future.timeout(const Duration(seconds: 1));
    expect(loads, 2, reason: 'The old REST snapshot was rejected.');
    expect(upgrades, 3);
    expect(sockets[1].closed, isTrue);
    expect(events.skip(edge).where((state) => state.quote != null), isEmpty);
    expect(events.last.closed!.last.timestamp, _open);
    now = _open + interval + 5;
    resumed.stream.add(_tick(_open + interval, now));
    expect(events.last.status, Preview34LiveStatus.fresh);
    expect(events.last.quote!.bar.timestamp, _open + interval);
  });

  test('reconnect rejects prior horizons and conflicting closed overlap',
      () async {
    const interval = 60000;
    final initial = [_bar(_open - interval)];
    final matching = [_bar(_open - interval), _bar(_open)];
    final altered = [
      _bar(_open - interval),
      const MarketBar(_open, TradeCandle(2, 3, 1, 2.5, sourceVolume: 4)),
    ];
    final snapshots = [initial, altered, matching];
    final sockets = List.generate(4, (_) => _Socket());
    var loads = 0, upgrades = 0;
    var now = _open + interval - 1;
    final events = <Preview34LiveState>[];
    final rejoined = Completer<void>();
    final feed = Preview34LiveCandles(
      pair: _pair,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
      loadSnapshot: () async => snapshots[loads++],
      openSocket: (_) async => sockets[upgrades++],
      retry: const Duration(milliseconds: 1),
      report: (state) {
        events.add(state);
        if (loads == 3 &&
            state.status == Preview34LiveStatus.awaitingTick &&
            !rejoined.isCompleted) {
          rejoined.complete();
        }
      },
    );
    addTearDown(() async {
      feed.stop();
      for (final socket in sockets) {
        if (socket.stream.hasListener)
          await socket.stream.close();
        else
          unawaited(socket.stream.close());
      }
    });
    feed.start(verifiedClosed: initial);
    await Future<void>.delayed(Duration.zero);
    sockets.first.stream.add(_tick(_open, now, finalBar: true));
    expect(events.last.closed!.last.timestamp, _open);
    final edge = events.length;
    sockets.first.stream.addError(StateError('retired socket'));

    await rejoined.future.timeout(const Duration(seconds: 1));
    expect(loads, 3);
    expect(upgrades, 4);
    expect(sockets.skip(1).take(2).every((socket) => socket.closed), isTrue,
        reason: 'Both rejected snapshots retire their parallel sockets');
    expect(events.skip(edge).where((state) => state.quote != null), isEmpty);
    expect(
      events.skip(edge).where((state) => state.closed != null).map(
            (state) => state.closed!.last.candle.close,
          ),
      [2],
    );
    now = _open + interval + 5;
    sockets.last.stream.add(_tick(_open + interval, now));
    expect(events.last.status, Preview34LiveStatus.fresh);
    expect(events.last.quote!.bar.timestamp, _open + interval);
  });

  test('forming and closing updates cannot contradict cumulative candles', () {
    for (final finalBar in [false, true]) {
      for (final payload in [
        (open: '2.1', high: '3', low: '1', volume: '4'),
        (open: '2', high: '2.9', low: '1', volume: '4'),
        (open: '2', high: '3', low: '1.1', volume: '4'),
        (open: '2', high: '3', low: '1', volume: '3.9'),
      ]) {
        final initial = [_bar(_open - 60000)];
        final ledger = Preview34LiveLedger(_pair, initial);
        final first = Preview34LiveTick.decode(
          _tick(_open, _open + 80),
          _pair,
          _open + 80,
        )!;
        expect(ledger.add(first), isTrue);
        final event = finalBar ? _open + 59999 : _open + 90;
        final regressed = Preview34LiveTick.decode(
          _tick(
            _open,
            event,
            n: 4,
            finalBar: finalBar,
            openPrice: payload.open,
            highPrice: payload.high,
            lowPrice: payload.low,
            volume: payload.volume,
          ),
          _pair,
          event,
        )!;
        expect(() => ledger.add(regressed), throwsFormatException);
        expect(ledger.forming, same(first));
        expect(ledger.closed.single, same(initial.single));
      }
    }
  });

  test(
    'loopback REST and WS recover without publishing contradictory quotes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final wsConnections = <WebSocket>[];
      final httpClient = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        httpClient.close(force: true);
        await server.close(force: true);
        // Stop does not wait for retired transport close handshakes.
        await Future.wait(wsConnections.map((socket) => socket.close()));
      });
      const attempts = 3;
      final origin = Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
      var snapshots = 0;
      server.listen((request) async {
        if (request.uri.path == '/kline') {
          await Future<void>.delayed(const Duration(milliseconds: 90));
          final socket = await WebSocketTransformer.upgrade(request);
          wsConnections.add(socket);
          socket.listen((_) {});
          socket.add(_tick(_open, _open + 80));
        } else if (request.uri.path == '/snapshot') {
          snapshots++;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          request.response.write(jsonEncode([_open - 60000]));
          await request.response.close();
        } else {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        }
      });
      final observed = <Preview34LiveState>[];
      final signals = StreamController<Preview34LiveState>();
      final cursor = StreamIterator(signals.stream);
      addTearDown(() async {
        await cursor.cancel();
        await signals.close();
      });
      final feed = Preview34LiveCandles(
        pair: _pair,
        clock: () => DateTime.fromMillisecondsSinceEpoch(_open + 100),
        loadSnapshot: () async {
          final response = await (await httpClient.getUrl(
            origin.replace(path: '/snapshot'),
          )).close();
          if (response.statusCode != 200) throw StateError('Fixture failed');
          final rows =
              jsonDecode(await utf8.decoder.bind(response).join()) as List;
          return rows.map((timestamp) => _bar(timestamp as int)).toList();
        },
        openSocket: (_) async => _LoopbackSocket(
          await WebSocket.connect(
            origin.replace(scheme: 'ws', path: '/kline').toString(),
            customClient: httpClient,
          ),
        ),
        report: (state) {
          observed.add(state);
          signals.add(state);
          if (state.status == Preview34LiveStatus.awaitingTick) {
            // Imitate an exchange update emitted after both transports join.
            scheduleMicrotask(
                () => wsConnections.last.add(_tick(_open, _open + 80)));
          }
        },
      );
      addTearDown(feed.stop);

      Future<Preview34LiveState> next(Preview34LiveStatus status) async {
        while (true) {
          if (!await cursor.moveNext().timeout(const Duration(seconds: 5))) {
            throw StateError('Feed reports ended before ${status.name}');
          }
          final result = cursor.current;
          if (result.status == status) return result;
        }
      }

      feed.start(verifiedClosed: [_bar(_open - 60000)]);
      await next(Preview34LiveStatus.fresh);
      for (var i = 0; i < attempts; i++) {
        final prior = observed.length;
        if (i == 1) {
          // A real TCP/WebSocket close, not just a mocked Stream event.
          unawaited(wsConnections.last.close());
        } else {
          wsConnections.last.add(_tick(_open, _open + 90, n: 4, volume: '3'));
        }
        final stale = await next(Preview34LiveStatus.stale);
        expect(stale.quote, isNull);
        final recovered = await next(Preview34LiveStatus.fresh);
        expect(recovered.quote!.bar.candle.sourceVolume, 4);
        expect(recovered.recoveryMs, inInclusiveRange(60, 4999));
        print(
          'controlled loopback recovery ${i + 1}: ${recovered.recoveryMs} ms',
        );
        expect(
          observed
              .skip(prior)
              .where(
                (state) =>
                    state.status != Preview34LiveStatus.fresh &&
                    state.quote != null,
              ),
          isEmpty,
        );
      }
      expect(snapshots, attempts);
      expect(wsConnections, hasLength(attempts + 1));
    },
  );

  test('a closing tick at the freshness deadline is never published', () async {
    const closeEvent = _open + 59999;
    const now = closeEvent + 4000;
    final socket = _Socket();
    final observed = <Preview34LiveState>[];
    final feed = Preview34LiveCandles(
      pair: _pair,
      openSocket: (_) async => socket,
      loadSnapshot: () async => [_bar(_open - 60000)],
      report: observed.add,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now),
    );
    addTearDown(feed.stop);
    feed.start(verifiedClosed: [_bar(_open - 60000)]);
    await Future<void>.delayed(Duration.zero);
    expect(observed.last.status, Preview34LiveStatus.awaitingTick);

    socket.stream.add(_tick(_open, closeEvent, finalBar: true));
    expect(observed.last.status, Preview34LiveStatus.awaitingTick);
    expect(observed.last.closed!.single.timestamp, _open - 60000);
    expect(observed.where((state) => state.quote != null), isEmpty);

    // A distinct update with one millisecond remaining is admissible.
    socket.stream.add(_tick(_open, closeEvent + 1, finalBar: true));
    expect(observed.last.status, Preview34LiveStatus.fresh);
    expect(observed.last.closed!.last.timestamp, _open);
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

final class _LoopbackSocket implements Preview34LiveSocket {
  const _LoopbackSocket(this.socket);
  final WebSocket socket;
  @override
  Stream<Object?> get messages => socket;
  @override
  Future<void> close() async {
    await socket.close();
  }
}
