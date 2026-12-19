import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_wire.dart';

const _now = 1797637537017;
TradeSymbol _symbol(String code) =>
    TradeSymbol(code, code, InstrumentKind.crypto, TradeSource.binance,
        spotCatalogAdmitted: true);

class _Socket implements PreviewTickerSocket {
  final incoming = StreamController<Object?>.broadcast(sync: true);
  int closed = 0;
  @override
  Stream<Object?> get messages => incoming.stream;

  @override
  Future<void> close() async {
    closed++;
    await incoming.close();
  }
}

String tick(String code, int now, {String close = '91.50000100'}) {
  final px = double.parse(close);
  return jsonEncode({
    'stream': '${code.toLowerCase()}@ticker',
    'data': {
      's': code,
      'e': '24hrTicker',
      'E': now,
      'C': now - 11,
      'O': now - 11 - 86400000,
      'c': close,
      'P': '2.25',
      'o': '89.00',
      'h': '100.00',
      'l': '88.00',
      'v': '10.00',
      'q': (px * 10).toStringAsFixed(8),
      'n': 20,
      'F': 113,
      'L': 132,
    },
  });
}

void main() {
  final btc = _symbol('BTCUSDT'), sol = _symbol('SOLUSDT');
  testWidgets(
      'verified packets coalesce by symbol and retired page cannot flush',
      (tester) async {
    final sessions = <_Socket>[];
    final batches = <Map<String, PreviewMarketStat>>[];
    final states = <PreviewTickerStatus>[];
    final feed = Preview34TickerFeed(
      clock: () => _now + 20,
      onState: (state, _) => states.add(state),
      onBatch: batches.add,
      open: (_, __) async {
        final socket = _Socket();
        sessions.add(socket);
        return socket;
      },
    );
    feed.start(Preview34TickerPlan([btc, sol]));
    await tester.pump();
    expect(states, [PreviewTickerStatus.connecting]);
    sessions.single.incoming.add(tick('BTCUSDT', _now));
    sessions.single.incoming.add(tick('BTCUSDT', _now + 10, close: '95.125'));
    sessions.single.incoming.add(tick('SOLUSDT', _now));
    expect(states.last, PreviewTickerStatus.live);
    expect(batches, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(batches.single.keys.toSet(), {'BTCUSDT', 'SOLUSDT'});
    expect(batches.single['BTCUSDT']!.rollingWindow!.last, '95.125');
    expect(
        batches.single['SOLUSDT']!.rollingWindow!.quoteVolume, '915.00001000');
    final retired = sessions.single;
    retired.incoming.add(tick('BTCUSDT', _now + 20));
    feed.start(Preview34TickerPlan([sol]));
    await tester.pump();
    expect(retired.closed, 1);
    expect(sessions.length, 2);
    await tester.pump(const Duration(milliseconds: 600));
    expect(batches.length, 1,
        reason: 'A late batch from the earlier page was discarded');
    sessions.last.incoming.add(tick('SOLUSDT', _now + 20, close: '97.25'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(batches.last['SOLUSDT']?.last, 97.25);
    feed.dispose();
    await tester.pump();
  });

  testWidgets('live freshness expires by symbol and is rechecked at batch publication',
      (tester) async {
    var now = _now;
    final socket = _Socket();
    final batches = <Map<String, PreviewMarketStat>>[];
    final feed = Preview34TickerFeed(
      clock: () => now,
      onBatch: batches.add,
      onState: (_, __) {},
      open: (_, __) async => socket,
    );
    feed.start(Preview34TickerPlan([btc, sol]));
    await tester.pump();
    socket.incoming.add(tick('BTCUSDT', now));
    await tester.pump(const Duration(milliseconds: 500));
    final bitcoin = batches.single['BTCUSDT']!;
    expect(bitcoin.streamEventTime, _now);
    expect(bitcoin.freshAt(bitcoin.closeTime + 4999), isTrue);
    expect(bitcoin.freshAt(bitcoin.closeTime + 5000), isFalse);
    now = _now + 4500;
    socket.incoming.add(tick('BTCUSDT', now));
    now = _now + 9500; // Clock advances before the buffered batch is emitted.
    socket.incoming.add(tick('SOLUSDT', now));
    await tester.pump(const Duration(milliseconds: 500));
    expect(batches.last.keys, ['SOLUSDT']);
    feed.dispose();
    await tester.pump();
  });

  testWidgets(
      'a retired handshake denial blocks scope changes until explicit retry',
      (tester) async {
    final requests = <(Preview34TickerPlan, Completer<PreviewTickerSocket>)>[];
    final cancel = <bool>[];
    final states = <(PreviewTickerStatus, PreviewSpotFailure?)>[];
    final feed = Preview34TickerFeed(
      onState: (state, issue) => states.add((state, issue)),
      onBatch: (_) => fail('a failed connection cannot publish'),
      open: (plan, cancelled) {
        final call = Completer<PreviewTickerSocket>();
        final i = requests.length;
        cancel.add(false);
        unawaited(cancelled.then((_) => cancel[i] = true));
        requests.add((plan, call));
        return call.future;
      },
    );
    feed.start(Preview34TickerPlan([btc]));
    await tester.pump();
    feed.start(Preview34TickerPlan([sol]));
    await tester.pump();
    expect(cancel, [true]);
    expect(requests, hasLength(1), reason: 'No parallel upgrade');
    requests.first.$2.completeError(
        const PreviewSpotFailure(PreviewSpotFailureKind.rateLimit));
    await tester.pump();
    expect(states.last.$1, PreviewTickerStatus.blocked);
    expect(states.last.$2?.kind, PreviewSpotFailureKind.rateLimit);
    feed.start(Preview34TickerPlan([sol]));
    await tester.pump(const Duration(seconds: 30));
    expect(requests, hasLength(1),
        reason: 'View changes do not retry a provider pause');
    feed.start(Preview34TickerPlan([sol]), manual: true);
    await tester.pump();
    expect(requests, hasLength(2));
    requests.last.$2.complete(_Socket());
    await tester.pump();
    feed.dispose();
    await tester.pump();
  });

  testWidgets(
      'unverified frames never mark live; idle retries use a finite budget',
      (tester) async {
    var calls = 0, published = 0;
    final states = <PreviewTickerStatus>[];
    final sockets = <_Socket>[];
    final feed = Preview34TickerFeed(
      clock: () => _now,
      idleLimit: const Duration(seconds: 1),
      retryBase: const Duration(seconds: 1),
      onState: (state, _) => states.add(state),
      onBatch: (_) => published++,
      open: (_, __) async {
        calls++;
        final socket = _Socket();
        sockets.add(socket);
        return socket;
      },
    );
    feed.start(Preview34TickerPlan([btc]));
    await tester.pump();
    sockets.single.incoming.add(tick('BTCUSDT', _now - 6000));
    await tester.pump(const Duration(seconds: 1));
    expect(states.last, PreviewTickerStatus.reconnecting);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 2);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 3);
    await tester.pump(const Duration(seconds: 1));
    expect(states.last, PreviewTickerStatus.snapshotsOnly);
    await tester.pump(const Duration(seconds: 30));
    expect(calls, 3);
    expect(published, 0);
    expect(states, isNot(contains(PreviewTickerStatus.live)));
    feed.dispose();
    await tester.pump();
  });

  testWidgets(
      'brief outages consume retries; a verified stable feed recovers the budget',
      (tester) async {
    var now = _now;
    final sessions = <_Socket>[];
    final states = <PreviewTickerStatus>[];
    final feed = Preview34TickerFeed(
      clock: () => now,
      idleLimit: const Duration(milliseconds: 500),
      retryBase: const Duration(milliseconds: 50),
      stableRecovery: const Duration(milliseconds: 1200),
      onState: (state, _) => states.add(state),
      onBatch: (_) {},
      open: (_, __) async {
        final socket = _Socket();
        sessions.add(socket);
        return socket;
      },
    );
    Future<void> elapsed(int ms) async {
      now += ms;
      await tester.pump(Duration(milliseconds: ms));
    }

    void packet() => sessions.last.incoming.add(tick('BTCUSDT', now));
    void disconnect() =>
        sessions.last.incoming.addError(StateError('transport closed'));
    feed.start(Preview34TickerPlan([btc]));
    await tester.pump();
    disconnect();
    await elapsed(50);
    expect(sessions, hasLength(2));
    packet();
    await elapsed(20);
    disconnect();
    await elapsed(50);
    expect(sessions, hasLength(2), reason: 'One packet must not reset retries');
    await elapsed(50);
    expect(sessions, hasLength(3));
    for (var i = 0; i < 6; i++) {
      packet();
      await elapsed(250);
    }
    expect(states.last, PreviewTickerStatus.live);
    disconnect();
    expect(states.last, PreviewTickerStatus.reconnecting);
    await elapsed(50);
    expect(sessions, hasLength(4),
        reason: 'Verified stability restored recovery');
    feed.dispose();
    await tester.pump();
  });

  testWidgets('more than the bounded frame burst does not enter the UI batch',
      (tester) async {
    final socket = _Socket();
    final results = <Map<String, PreviewMarketStat>>[];
    final states = <PreviewTickerStatus>[];
    final feed = Preview34TickerFeed(
      clock: () => _now,
      onState: (state, _) => states.add(state),
      onBatch: results.add,
      open: (_, __) async => socket,
    );
    feed.start(Preview34TickerPlan([btc]));
    await tester.pump();
    for (var i = 0; i < 121; i++) {
      socket.incoming.add(tick('BTCUSDT', _now));
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(states.last, PreviewTickerStatus.reconnecting);
    expect(results, isEmpty);
    expect(socket.closed, 1);
    feed.dispose();
    await tester.pump();
  });
}
