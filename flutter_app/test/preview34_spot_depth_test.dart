import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart'
    show PreviewSpotFailure, PreviewSpotFailureKind;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'preview34_chart_journey_test.dart' show syntheticChartFixture;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_depth.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_feed.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_spot_ticker_wire.dart';

class _Socket implements PreviewTickerSocket {
  final stream = StreamController<Object?>();
  @override
  Stream<Object?> get messages => stream.stream;
  @override
  Future<void> close() => stream.close();
}

const btc = TradeSymbol('BTCUSDT', 'BTCUSDT', InstrumentKind.crypto,
    TradeSource.binance, spotCatalogAdmitted: true);
final snapshots = (jsonDecode(File('test/fixtures/spot_depth_btcusdt.json')
    .readAsStringSync())['snapshots'] as List).cast<Map<String, dynamic>>();
String frame(Map data, {String symbol = 'btcusdt'}) =>
    jsonEncode({'stream': '$symbol@depth20', 'data': data});

void main() {
  test('heatmap clips old peaks and preserves exact prices, sides and gaps', () {
    final price = BigInt.parse('9007199254740993000001');
    final frames = List<DepthFrame>.generate(25, (i) => (
      sequence: i, received: i,
      bids: [(price: i == 1 ? price - BigInt.one : price,
              size: BigInt.from(i == 0 ? 999 : i))],
      asks: [(price: i == 1 ? price : price + BigInt.one, size: BigInt.from(50))],
    ));
    final window = DepthHeatmapWindow(frames);
    frames.last.bids.clear();
    expect(window.peak, BigInt.from(50));
    expect(window.sizes(price, bid: true),
        [null, for (var i = 2; i <= 24; i++) BigInt.from(i)]);
    expect(window.sizes(price, bid: false),
        [BigInt.from(50), ...List<BigInt?>.filled(23, null)]);
    expect(window.sizes(price - BigInt.one, bid: true).first, BigInt.one);
  });

  test('displayed imbalance uses symmetric depth, exact rounding and no padding', () {
    DepthLevel level(int n) => (price: BigInt.one, size: BigInt.from(n) * BigInt.from(10).pow(23));
    DepthFrame sample(int a, int b) => (sequence: 1, received: 0,
        bids: [level(a), level(b)], asks: [level(b), level(a)]);
    expect(ObservedSpotDepth.imbalance(sample(2, 1), 1), 3333);
    expect(ObservedSpotDepth.imbalance(sample(1, 2), 1), -3333);
    expect(ObservedSpotDepth.imbalance(sample(7, 1), 2), 0);
    expect(ObservedSpotDepth.imbalance(sample(7, 1), 5), isNull);
    expect(() => ObservedSpotDepth.imbalance(sample(7, 1), 0), throwsRangeError);
  });

  testWidgets('depth selector recomputes the latest frame and disconnect clears it', (tester) async {
    final socket = _Socket();
    await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
        symbol: btc, current: () => true, open: (_, lease) async => socket)));
    await tester.pump();
    socket.stream.add(frame({'lastUpdateId': 11, 'bids': [['99','3']], 'asks': [['101','1']]}));
    await tester.idle();
    await tester.pump();
    const key = Key('depth-imbalance');
    expect(tester.widget<Text>(find.byKey(key)).data, '—');
    await tester.tap(find.byKey(const Key('depth-imbalance-levels')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuItem<int>).first);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(key)).data, '+50.00%');
    socket.stream.add(frame({'lastUpdateId': 12, 'bids': [['99','1']], 'asks': [['101','3']]}));
    await tester.idle();
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(key)).data, '-50.00%');
    unawaited(socket.close());
    await tester.idle();
    await tester.pump();
    expect(find.byKey(key), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('symbol replacement revokes the pending book and clears the heatmap', (tester) async {
    const eth = TradeSymbol('ETHUSDT', 'ETHUSDT', InstrumentKind.crypto,
        TradeSource.binance, spotCatalogAdmitted: true);
    final pending = Completer<PreviewTickerSocket>();
    final stale = _Socket(), fresh = _Socket(), back = _Socket();
    final queries = <String>[];
    Widget screen(TradeSymbol symbol) => MaterialApp(home: Preview34SpotDepth(
        symbol: symbol, current: () => true, open: (plan, lease) async {
      queries.add(plan.destination.query);
      if (queries.length == 1) return pending.future;
      return queries.length == 2 ? fresh : back;
    }));
    await tester.pumpWidget(screen(btc));
    await tester.pumpWidget(screen(eth));
    pending.complete(stale);
    await tester.pump();
    expect(stale.stream.isClosed, isTrue);
    expect(fresh.stream.hasListener, isTrue);
    fresh.stream.add(frame(snapshots.last, symbol: 'ethusdt'));
    await tester.pump();
    await tester.pump();
    expect(find.text('#105799988801'), findsOneWidget);
    await tester.pumpWidget(screen(btc));
    expect(fresh.stream.isClosed, isTrue);
    expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
    await tester.pump();
    back.stream.add(frame(snapshots.first));
    await tester.pump();
    await tester.pump();
    expect(find.text('#105799984164'), findsOneWidget);
    expect(queries, ['streams=btcusdt@depth20', 'streams=ethusdt@depth20', 'streams=btcusdt@depth20']);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(back.stream.isClosed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('return from background on another market never republishes stale depth', (tester) async {
    const eth = TradeSymbol('ETHUSDT', 'ETHUSDT', InstrumentKind.crypto,
        TradeSource.binance, spotCatalogAdmitted: true);
    final sockets = <_Socket>[];
    Widget view(TradeSymbol symbol) => MaterialApp(home: Preview34SpotDepth(
        symbol: symbol, current: () => true, open: (_, lease) async {
          final socket = _Socket();
          sockets.add(socket);
          return socket;
        }));
    Future<void> send(Map data, String code) async {
      sockets.last.stream.add(frame(data, symbol: code));
      await tester.idle();
      await tester.pump();
    }
    await tester.pumpWidget(view(btc));
    await tester.pump();
    await send(snapshots.first, 'btcusdt');
    expect(find.byKey(const Key('spot-depth-ladder')), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    try {
      await tester.pumpWidget(view(eth));
      expect(sockets.single.stream.isClosed, isTrue);
      expect(find.byKey(const Key('depth-received')), findsNothing);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump();
    expect(sockets, hasLength(2));
    await send({...snapshots.first, 'lastUpdateId': 5}, 'ethusdt');
    expect(find.text('#5'), findsOneWidget);
    await tester.pumpWidget(view(btc));
    await tester.pump();
    expect(sockets, hasLength(3));
    await send(snapshots.first, 'btcusdt');
    expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
    expect(find.byKey(const Key('depth-received')), findsNothing);
    await send(snapshots.last, 'btcusdt');
    expect(find.text('#105799988801'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(sockets.every((s) => s.stream.isClosed), isTrue);
    expect(tester.takeException(), isNull);
  });

  test('rolling heatmap retains 120 snapshots and respects the cursor', () {
    final book = ObservedSpotDepth('BTCUSDT');
    for (var i = 1; i <= 125; i++) {
      final event = frame({...snapshots.first, 'lastUpdateId': i});
      expect(book.accept(event, i), isTrue);
      expect(book.accept(event, i), isFalse);
    }
    expect(book.through(5), isEmpty);
    expect(book.through(6).single.sequence, 6);
    expect(book.through(125).map((f) => f.sequence), List.generate(120, (i) => i + 6));
    expect(book.through(4124), hasLength(120));
    expect(book.through(4125), isEmpty);
  });

  testWidgets('mount while inactive waits for foreground before opening depth', (tester) async {
    final sockets = <_Socket>[];
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
        symbol: btc, current: () => true, open: (plan, _) async {
          sockets.add(_Socket());
          return sockets.last;
        })));
      await tester.pump(const Duration(seconds: 15));
      expect(sockets, isEmpty);
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump();
    expect(sockets.single.stream.hasListener, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(sockets.single.stream.isClosed, isTrue);
  });

  test('two public snapshots, synthetic arrival clock, no inferred updates', () {
    final depth = ObservedSpotDepth('BTCUSDT');
    expect(depth.accept(frame(snapshots.first), 100), isTrue);
    expect(depth.through(99), isEmpty);
    expect(depth.accept(frame(snapshots.first), 101), isFalse);
    expect(depth.accept(frame(snapshots.last), 500), isTrue);
    expect(depth.through(499).single.sequence, 105799984164);
    final visible = depth.through(500);
    expect(visible.length, 2);
    final totals = ObservedSpotDepth.cumulative(visible.first.bids);
    expect(totals.first, visible.first.bids.first.size);
    expect(totals.last, BigInt.parse('277794000'));
    expect(ObservedSpotDepth.cumulative(visible.last.asks).last, BigInt.parse('2995000'));
    expect(visible.last.sequence, 105799988801);
    expect(visible.first.bids.fold<BigInt>(BigInt.zero, (s, l) => s+l.size), BigInt.parse('277794000'));
    expect(visible.last.asks.fold<BigInt>(BigInt.zero, (s, l) => s+l.size), BigInt.parse('2995000'));
    expect(depth.through(4500), isEmpty);
    expect(() => depth.accept(frame(snapshots.first), 501), throwsFormatException);
    expect(depth.through(501), isEmpty);
    expect(depth.accept(frame(snapshots.last), 502), isFalse);
  });

  test('disconnect on identity, crossed book, invalid quantity and conflicting ID', () {
    for (final invalid in [
      frame(snapshots.last, symbol: 'ethusdt'),
      frame({...snapshots.last, 'bids': snapshots.last['asks']}),
      frame({...snapshots.last, 'asks': [['50000', '0']]}),
      frame({...snapshots.last, 'lastUpdateId': snapshots.first['lastUpdateId']}),
      frame({...snapshots.last, 'U': 1}),
    ]) {
      final depth = ObservedSpotDepth('BTCUSDT');
      depth.accept(frame(snapshots.first), 1);
      expect(() => depth.accept(invalid, 2), throwsFormatException);
      expect(depth.through(2), isEmpty);
    }
    final plan = Preview34TickerPlan.depth(btc);
    expect(plan.permitsUpgrade('GET', Uri.parse('https://data-stream.binance.vision/stream?streams=btcusdt@depth20')), isTrue);
    expect(plan.permitsUpgrade('GET', Uri.parse('https://data-stream.binance.vision/stream?streams=btcusdt@ticker')), isFalse);
  });

  testWidgets('chart workspace to public depth and back closes subscription', (tester) async {
    final socket = _Socket();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true, symbols: symbols, onAccount: () {}, onImmersive: (_) {},
      loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval),
      openDepth: (plan, cancelled) async => socket,
    ))));
    await tester.pumpAndSettle();
    for (final key in ['preview34-chart-more', 'chart-workspace', 'workspace-spot-depth']) {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pump();
      if (key != 'workspace-spot-depth') await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));
    expect(socket.stream.hasListener, isTrue);
    socket.stream.add(frame(snapshots.first));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('spot-depth-ladder')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(socket.stream.isClosed, isTrue);
    expect(find.byKey(const Key('preview34-chart-more')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final revoke in [true, false]) {
    testWidgets('pending depth handshake loses its lease on ${revoke ? "Replay" : "timeout"}', (tester) async {
      var active = true;
      var cancelled = false;
      var calls = 0;
      final pending = Completer<PreviewTickerSocket>();
      final lateSocket = _Socket();
      final replacement = _Socket();
      await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
        symbol: btc, current: () => active, open: (plan, stop) {
          if (++calls > 1) return Future.value(replacement);
          unawaited(stop.then<void>((_) { cancelled = true; }));
          return pending.future;
        })));
      active = !revoke;
      await tester.pump(revoke ? const Duration(milliseconds: 300) : const Duration(seconds: 12));
      expect(cancelled, isTrue);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(calls, revoke ? 1 : 2);
      pending.complete(lateSocket);
      await tester.pump();
      expect(lateSocket.stream.isClosed, isTrue);
      expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
      if (!revoke) {
        replacement.stream.add(frame(snapshots.last));
        await tester.idle();
        await tester.pump();
        expect(find.text('#105799988801'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  for (final kind in [PreviewSpotFailureKind.access, PreviewSpotFailureKind.rateLimit]) {
    testWidgets('foreground cannot retry a depth refusal: $kind', (tester) async {
      var calls = 0;
      final socket = _Socket();
      await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
        symbol: btc, current: () => true, open: (plan, _) async {
          if (++calls == 1) throw PreviewSpotFailure(kind);
          return socket;
        })));
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(seconds: 20));
      }
      expect(calls, 1);
      await tester.tap(find.byKey(const Key('depth-retry')));
      await tester.pump();
      expect(calls, 2);
      socket.stream.add(frame(snapshots.last));
      await tester.idle();
      await tester.pump();
      expect(find.byKey(const Key('spot-depth-ladder')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(socket.stream.isClosed, isTrue);
    });
  }

  testWidgets('background clears DOM and resume requires newer depth', (tester) async {
    final sockets = <_Socket>[];
    await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
      symbol: btc, current: () => true, open: (plan, _) async {
        sockets.add(_Socket());
        return sockets.last;
      })));
    await tester.pump();
    Future<void> send(Map data) async {
      sockets.last.stream.add(frame(data));
      await tester.idle();
      await tester.pump();
    }
    await send(snapshots.first);
    expect(find.text('#105799984164'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 15));
    expect(sockets.single.stream.isClosed, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(sockets, hasLength(2));
    await send(snapshots.first);
    expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
    await send(snapshots.last);
    expect(find.text('#105799988801'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('duplicate cannot postpone expiry or revive a reconnected ladder', (tester) async {
    final sockets = <_Socket>[];
    await tester.pumpWidget(MaterialApp(home: Preview34SpotDepth(
      symbol: btc, current: () => true, open: (plan, _) async {
        final next = _Socket();
        sockets.add(next);
        return next;
      })));
    await tester.pump();
    Future<void> send(Map data) async {
      sockets.last.stream.add(frame(data));
      await tester.idle();
      await tester.pump();
    }
    await send(snapshots.first);
    expect(find.text('#105799984164'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await send(snapshots.first);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(sockets.single.stream.isClosed, isTrue);
    expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
    expect(find.byKey(const Key('depth-received')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(sockets, hasLength(2));
    await send(snapshots.first);
    expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
    await send(snapshots.last);
    expect(find.text('#105799988801'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(sockets.last.stream.isClosed, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['ar','en']) {
    testWidgets('narrow depth reconnect and revoked chart $lang', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sockets = <_Socket>[];
      var active = true;
      final out = Platform.environment['TL_DEPTH_CAPTURE'];
      if (out != null) {
        await tester.runAsync(() async {
          for (final pair in [('DepthArabic','QUANT_AR_FONT'),('DepthLatin','QUANT_EN_FONT'),
              ('MaterialIcons','QUANT_ICON_FONT')]) {
            final bytes = File(Platform.environment[pair.$2]!).readAsBytesSync();
            await (FontLoader(pair.$1)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
          }
        });
      }
      const capture = Key('depth-capture');
      await tester.pumpWidget(RepaintBoundary(key: capture, child: MaterialApp(
        theme: out == null ? null : ThemeData(brightness: lang == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: 'DepthLatin', fontFamilyFallback: const ['DepthArabic']),
        locale: Locale(lang), supportedLocales: const [Locale('ar'),Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Preview34SpotDepth(symbol: btc, current: () => active, open: (plan, _) async {
          expect(plan.destination.query, 'streams=btcusdt@depth20');
          final socket = _Socket();
          sockets.add(socket);
          return socket;
        }))));
      await tester.pump();
      sockets.single.stream.add(frame(snapshots.first));
      await tester.pump();
      await tester.pump();
      expect(find.text('#105799984164'), findsOneWidget);
      expect(find.text('45189.28'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('depth-received')), findsOneWidget);
      await tester.tap(find.byKey(const Key('depth-cumulative')));
      await tester.pumpAndSettle();
      expect(find.text(lang == 'ar' ? 'التراكمي' : 'Cumulative'), findsOneWidget);
      unawaited(sockets.single.close());
      // Deliver the asynchronous done event before rendering the first disconnected frame.
      await tester.idle();
      expect(sockets.single.stream.isClosed, isTrue);
      await tester.pump();
      expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
      expect(find.byKey(const Key('depth-received')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(sockets, hasLength(2));
      sockets.last.stream.add(frame(snapshots.last));
      await tester.pump();
      await tester.pump();
      expect(find.text('#105799988801'), findsOneWidget);
      if (out != null) {
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$out/depth-$lang.png').writeAsBytesSync(png!.buffer.asUint8List());
          image.dispose();
        });
      }
      active = false;
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const Key('spot-depth-ladder')), findsNothing);
      expect(sockets.last.stream.isClosed, isTrue);
      expect(find.byKey(const Key('depth-received')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
}
