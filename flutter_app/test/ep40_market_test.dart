import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_market.dart';
import 'package:tradelab_flutter/engineering_preview/preview_ctrader_foreground.dart';

void main() {
  test('forming Bid buckets do not invent closed records, ticks or gap fills', () {
    expect(() => Ep40FormingBid('D1'), throwsFormatException);
    expect(() => Ep40FormingBid('M0'), throwsFormatException);
    final bars = Ep40FormingBid('M3');
    PreviewBidAsk tick(int time, double bid) =>
        PreviewBidAsk(time, bid, bid + 1, 1, false);
    expect(bars.add(tick(180001, 10)), isTrue);
    expect(bars.add(tick(180002, 12)), isTrue);
    expect(bars.add(tick(180003, 8)), isTrue);
    expect(bars.add(tick(180004, 9)), isTrue);
    expect(bars.add(tick(180002, 50)), isFalse);
    expect(bars.add(tick(180010, double.nan)), isFalse);
    expect(bars.bar!.open, 10);
    expect(bars.bar!.high, 12);
    expect(bars.bar!.low, 8);
    expect(bars.bar!.close, 9);
    expect(bars.bar!.ticks, isNull);
    expect(bars.add(tick(360000, 11)), isTrue);
    expect(bars.bar!.timestamp, 360000);
    expect(bars.bar!.open, 11);
    bars.interrupt();
    expect(bars.bar, isNull);
    expect(bars.add(tick(359999, 9)), isFalse);
    expect(bars.add(tick(900002, 35)), isTrue);
    expect(bars.bar!.open, 35);
    expect(bars.bar!.timestamp, 900000);
  });

  testWidgets('exact displayed balance, provisional Bid and closed reconciliation',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester);
    expect(find.text('100.53099944'), findsOneWidget);
    expect(find.byKey(const ValueKey('ep40-market-chart')), findsOneWidget);
    flow.quote(100);
    await tester.pump();
    expect(find.text('100'), findsOneWidget);
    expect(find.text('101'), findsOneWidget);
    expect(find.textContaining('O 100.0'), findsOneWidget);
    flow.clock = flow.clock.add(const Duration(seconds: 2));
    flow.quote(104);
    await tester.pump();
    expect(flow.rollovers, 1);
    expect(find.textContaining('O 104.0'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('104'), findsNothing);
    expect(find.byKey(const ValueKey('ep40-forming')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('renew after 25s closes over 300s and stop on policy denial',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester);
    for (var i = 0; i < 13; i++) {
      flow.quote(101);
      await tester.pump();
      flow.clock = flow.clock.add(const Duration(seconds: 25));
      await tester.pump(const Duration(seconds: 25));
      flow.sockets.last.finish(1012);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(flow.issued, i + 2);
      expect(flow.sockets.length, i + 2);
      expect(find.text('101'), findsNothing);
    }
    flow.quote(102);
    await tester.pump();
    expect(flow.denials, 0);
    flow.sockets.last.finish(1008);
    await tester.pump();
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('102'), findsNothing);
    expect(find.text('100.53099944'), findsNothing);
    expect(find.text('Owner verification required'), findsOneWidget);
    expect(flow.issued, 14);
    expect(flow.denials, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('invalid period, symbol turnover, app pause and disconnect clear data',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester, period: 'MN1');
    expect(flow.issued, 0);
    await flow.mount(tester);
    flow.quote(100);
    await tester.pump();
    expect(find.text('100'), findsOneWidget);
    final old = flow.sockets.last;
    await flow.mount(tester, symbol: 8);
    expect(old.closed, isTrue);
    expect(find.text('100'), findsNothing);
    flow.quote(91, symbol: 7);
    await tester.pump();
    expect(find.text('91'), findsNothing);
    flow.quote(93, symbol: 8);
    await tester.pump();
    expect(find.text('93'), findsOneWidget);
    // Assert the mask while frames can still paint, before background pause.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(flow.sockets.last.closed, isTrue);
    expect(find.text('93'), findsNothing);
    expect(find.text('100.53099944'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await flow.mount(tester, symbol: 8, active: false);
    expect(flow.sockets.last.closed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('network retry budget, manual reconnect and expiry renewal',
      (tester) async {
    final flow = _Flow()..unreachable = true;
    await flow.mount(tester);
    for (final seconds in [1, 2, 4, 8]) {
      await tester.pump(Duration(seconds: seconds));
    }
    expect(flow.issued, 4);
    expect(flow.denials, 0);
    expect(find.text('Reconnect'), findsOneWidget);
    flow.unreachable = false;
    await tester.tap(find.text('Reconnect'));
    await tester.pump();
    await tester.pump();
    expect(flow.sockets.length, 1);
    await tester.pump(const Duration(seconds: 40));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(flow.sockets.first.closed, isTrue);
    expect(flow.issued, 6);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('balance expires from its observation time without waiting for the next socket',
      (tester) async {
    final flow = _Flow()..balanceAge = 14000;
    await flow.mount(tester);
    expect(find.text('100.53099944'), findsOneWidget);
    flow.clock = flow.clock.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('100.53099944'), findsOneWidget);
    flow.clock = flow.clock.add(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('100.53099944'), findsNothing);
    flow.quote(103);
    await tester.pump();
    expect(find.text('103'), findsOneWidget);
    expect(flow.issued, 1);
    expect(flow.denials, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('balance renews before expiry without changing the stream or rolling back',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester);
    expect(flow.balanceReads, 1);
    flow.amount = '200.8901';
    await flow.advance(tester, 10);
    expect(flow.balanceReads, 2);
    expect(find.text(flow.amount), findsOneWidget);
    expect(find.text('100.53099944'), findsNothing);
    flow.balanceAge = 11000;
    flow.amount = '12.345';
    await flow.advance(tester, 10);
    expect(find.text('200.8901'), findsOneWidget);
    expect(find.text('12.345'), findsNothing);
    expect(flow.balanceReads, 3);
    expect(flow.issued, 1);
    await flow.advance(tester, 6);
    expect(find.text('200.8901'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pending refresh cannot overlap or resurrect values while inactive',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester, arabic: true);
    final pending = Completer<void>();
    flow.waitForBalance = pending;
    flow.amount = '205.42';
    await flow.advance(tester, 10);
    await flow.advance(tester, 11);
    expect(flow.balanceReads, 2);
    expect(find.text('100.53099944'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    pending.complete();
    await tester.pump();
    await flow.advance(tester, 60);
    expect(find.text('205.42'), findsNothing);
    expect(flow.balanceReads, 2);
    expect(flow.issued, 1);
    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('authorization loss on balance renewal retires quotes and timers',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester);
    flow.quote(151);
    await tester.pump();
    expect(find.text('151'), findsOneWidget);
    flow.rejectBalance = true;
    await flow.advance(tester, 10);
    expect(flow.sockets.single.closed, isTrue);
    expect(find.text('Owner verification required'), findsOneWidget);
    expect(find.text('100.53099944'), findsNothing);
    await flow.advance(tester, 120);
    expect(flow.balanceReads, 2);
    expect(flow.issued, 1);
    expect(flow.denials, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual recovery after missed periods requests closed history exactly once',
      (tester) async {
    final flow = _Flow()..unreachable = true;
    await flow.mount(tester);
    for (final seconds in [1, 2, 4, 8]) {
      await tester.pump(Duration(seconds: seconds));
    }
    flow.clock = flow.clock.add(const Duration(minutes: 3));
    flow.unreachable = false;
    await tester.tap(find.text('Reconnect'));
    await tester.pump();
    await tester.pump();
    flow.quote(99);
    flow.quote(101);
    await tester.pump();
    expect(flow.rollovers, 1);
    expect(find.textContaining('O 99.0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tick within clock tolerance cannot start a future bucket',
      (tester) async {
    final flow = _Flow();
    await flow.mount(tester);
    flow.quote(93);
    flow.quote(105, aheadMs: 1000);
    await tester.pump();
    expect(flow.rollovers, 0);
    expect(find.text('105'), findsNothing);
    expect(find.textContaining('O 93.0'), findsOneWidget);
    flow.clock = flow.clock.add(const Duration(seconds: 1));
    flow.quote(105);
    await tester.pump();
    expect(flow.rollovers, 1);
    expect(find.textContaining('O 105.0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final ar in [true, false]) {
    testWidgets('inspect the earliest of 512 closed candles, zoom and resume $ar',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final flow = _Flow();
      final end = DateTime.utc(2030).millisecondsSinceEpoch;
      final rows = [
        for (var i = 0; i < 512; i++)
          Ep40Candle(timestamp: end - (512 - i) * 60000,
              open: i + 20.0, high: i + 22.0, low: i + 19.0, close: i + 21.0),
      ];
      await flow.mount(tester, arabic: ar, closed: rows);
      final plot = find.byKey(const Key('ep40-market-chart'));
      final past = find.byKey(const Key('ep40-chart-past'));
      final range = find.byKey(const Key('ep40-chart-utc'));
      final point = find.byKey(const Key('ep40-chart-inspection'));
      String bounds() => tester.widget<Text>(range).data!;
      final start = bounds();
      expect(start, endsWith('2029-12-31 23:59 UTC'));
      expect(start, isNot(contains('15:28')));
      await tester.timedDrag(plot, const Offset(4800, 0),
          const Duration(milliseconds: 450));
      await tester.pump();
      expect(past, findsOneWidget);
      expect(bounds(), startsWith('2029-12-31 15:28 UTC'));
      await tester.tapAt(tester.getTopLeft(plot) + const Offset(4, 55));
      await tester.pump();
      expect(tester.widget<Text>(point).data, contains('O 20.0  H 22.0  L 19.0  C 21.0'));
      final oldBounds = bounds();
      flow.quote(1190);
      await tester.pump();
      expect(bounds(), oldBounds);
      expect(point, findsOneWidget);
      expect(find.byKey(const Key('ep40-forming')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ep40-chart-zoom-in')));
      await tester.pump();
      expect(bounds(), isNot(oldBounds));
      expect(point, findsNothing);
      expect(flow.issued, 1);
      await tester.tap(find.byKey(const Key('ep40-chart-latest')));
      await tester.pump();
      expect(past, findsNothing);
      expect(bounds(), endsWith('2030-01-01 00:00 UTC'));
      await tester.tapAt(tester.getTopRight(plot) + const Offset(-4, 55));
      await tester.pump();
      expect(point, findsNothing, reason: 'A sampled candle is never a broker close');
      await tester.tapAt(tester.getTopRight(plot) + const Offset(-12, 55));
      await tester.pump();
      expect(tester.widget<Text>(point).data, contains('23:59 UTC'));
      await flow.mount(tester, arabic: ar, closed: rows, active: false);
      expect(point, findsNothing);
      expect(plot, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('invalid early history cannot hide behind a shorter valid suffix',
      (tester) async {
    final flow = _Flow();
    final end = DateTime.utc(2030).millisecondsSinceEpoch;
    final rows = [
      for (var i = 0; i < 128; i++)
        Ep40Candle(timestamp: end - (128 - i) * 60000 + (i == 0 ? 1 : 0),
            open: 2, high: 2, low: 2, close: 2),
    ];
    await flow.mount(tester, closed: rows);
    expect(find.byKey(const Key('ep40-market-chart')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('late upgrade is closed, invalid balance rejected, null ticket terminal',
      (tester) async {
    final pending = Completer<WebSocket>();
    final flow = _Flow()..badBalance = true;
    await flow.mount(tester, dial: (_) => pending.future);
    expect(find.text('100.53099944'), findsNothing);
    flow.deny = true;
    await flow.mount(tester, symbol: 8, arabic: true);
    final lateSocket = _Socket();
    pending.complete(lateSocket);
    await tester.pump();
    expect(lateSocket.closed, isTrue);
    expect(lateSocket.frames.hasListener, isFalse);
    expect(flow.denials, 1);
    expect(find.text('يلزم التحقق من المالك'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

class _Flow {
  final List<_Socket> sockets = [];
  int balanceAge = 0, balanceReads = 0;
  bool rejectBalance = false;
  String amount = '100.53099944';
  Completer<void>? waitForBalance;
  Future<void> advance(WidgetTester tester, int seconds) async {
    final elapsed = Duration(seconds: seconds);
    clock = clock.add(elapsed);
    await tester.pump(elapsed);
    await tester.pump();
  }

  DateTime clock = DateTime.utc(2030, 1, 1, 0, 0, 59);
  bool deny = false, unreachable = false, badBalance = false;
  int issued = 0, rollovers = 0, denials = 0;

  Future<void> mount(WidgetTester tester,
      {int symbol = 7,
      String period = 'M1',
      bool active = true,
      bool arabic = false,
      List<Ep40Candle>? closed,
      PreviewQuoteDial? dial}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Ep40MarketPanel(
            active: active,
            arabic: arabic,
            symbol: symbol,
            period: period,
            symbolName: 'Demo symbol',
            history: closed ?? [
              Ep40Candle(
                timestamp: DateTime.utc(2029, 12, 31, 23, 59)
                    .millisecondsSinceEpoch,
                open: 98,
                low: 97,
                high: 100,
                close: 99,
                ticks: 8,
              )
            ],
            now: () => clock,
            onHistoryNeeded: () => rollovers++,
            onAuthorizationLost: () => denials++,
            issueTicket: (id) async {
              issued++;
              if (unreachable) throw const SocketException('offline');
              if (deny) return null;
              return PreviewQuoteCapability(
                symbol: id,
                ticket: issued.toString().padLeft(43, 'A'),
                expires: clock.add(const Duration(seconds: 45)),
              );
            },
            dial: dial ??
                (_) async {
                  final socket = _Socket();
                  sockets.add(socket);
                  return socket;
                },
            loadBalance: () async {
              balanceReads++;
              if (rejectBalance) throw const Ep40MarketDenied();
              if (waitForBalance != null) await waitForBalance!.future;
              return {
                'scope': badBalance ? 'trading' : 'accounts',
                'demo': true,
                'asOfUtcMs': clock.millisecondsSinceEpoch - balanceAge,
                'depositAssetId': 2,
                'balance': amount,
              };
            },
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  void quote(int bid, {int symbol = 7, int aheadMs = 0}) {
    sockets.last.frames.add(jsonEncode({
      'type': 'quote',
      'symbol': symbol,
      'timestamp': clock.millisecondsSinceEpoch + aheadMs,
      'bid': bid,
      'ask': bid + 1,
      'spread': 1,
      'gapUnverified': false,
    }));
  }
}

class _Socket implements WebSocket {
  final frames = StreamController<dynamic>(sync: true);
  bool closed = false;

  @override
  int? closeCode;

  void finish(int code) {
    closeCode = code;
    unawaited(frames.close());
  }

  @override
  StreamSubscription<dynamic> listen(void Function(dynamic)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      frames.stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    if (!frames.isClosed) unawaited(frames.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
