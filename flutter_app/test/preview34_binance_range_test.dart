import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/data/fixed_tick_renko.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_binance_range.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const _time = 1700000000000;
const _metadata = {
  'symbols': [
    {
      'symbol': 'BTCUSDT',
      'status': 'TRADING',
      'isSpotTradingAllowed': true,
      'filters': [
        {'filterType': 'PRICE_FILTER', 'tickSize': '0.01000000'}
      ]
    },
  ],
};

Map<String, Object> _trade(int i, int cents) => {
      'id': 1000 + i,
      'time': _time + i ~/ 2,
      'price': '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}',
      'qty': '0.0010',
      'isBuyerMaker': i.isEven,
    };

BinanceTradeRange _snapshot(List<Map<String, Object>> raw,
        [int cutoff = _time + 5000]) =>
    BinanceTradeRange.admit(
        symbol: 'BTCUSDT',
        exchangeInfo: _metadata,
        individualTrades: raw,
        cutoffUtcMs: cutoff);

void main() {
  test(
      'admission keeps same-ms ID order, trims exact cutoff, rejects gaps and off-grid prices',
      () {
    final a = [_trade(0, 10001), _trade(1, 10022), _trade(2, 10001)];
    final admitted = _snapshot(a, _time);
    expect(admitted.trades.map((t) => t.id), [1000, 1001]);
    expect(admitted.tickUnits, 1000000);
    expect(() => _snapshot([a[0], a[2]]), throwsFormatException);
    expect(
        () => _snapshot([
              a[0],
              {...a[1], 'price': '100.221'}
            ]),
        throwsFormatException);
    expect(
        () => _snapshot([
              a[0],
              {...a[1], 'time': _time - 1}
            ]),
        throwsFormatException);
    expect(() => _snapshot(a, _time - 1), throwsFormatException);
  });

  test(
      'independent streaming oracle: exact high-low boundary, jumps, and cutoffs',
      () {
    final rng = Random(3012);
    final cents = <int>[10000, 10010, 9990, 12122, 12122];
    for (var i = 5; i < 900; i++) {
      cents.add(cents.last + rng.nextInt(91) - 45);
    }
    final snapshot =
        _snapshot([for (final (i, price) in cents.indexed) _trade(i, price)]);
    for (final width in [1, 20, 35, 100, 500]) {
      var first = 0;
      final expected = <(int, int, int, int, int)>[];
      for (var i = 1; i < cents.length; i++) {
        final samples = cents.sublist(first, i + 1)..sort();
        if (samples.last - samples.first < width) continue;
        expected.add((i, cents[first], samples.last, samples.first, cents[i]));
        first = i;
      }
      final projected = snapshot.project(width);
      expect(
          projected.events.map((b) => (
                b.sourceOrdinal,
                b.open ~/ 1000000,
                b.high ~/ 1000000,
                b.low ~/ 1000000,
                b.close ~/ 1000000
              )),
          expected);
      for (final cutoff in [0, 1, 2, 4, 5, 17, 70, 599, 900]) {
        expect(snapshot.project(width, revealedSourceCount: cutoff).events,
            projected.events.where((b) => b.sourceOrdinal < cutoff));
      }
      if (projected.events.isNotEmpty) {
        final address =
            projected.addressAt(0, revealedSourceCount: cents.length)!;
        final witness =
            projected.resolve(address, revealedSourceCount: cents.length)!;
        expect(witness.market.priceUnits, witness.display.close);
        expect(
            projected.resolve(address,
                revealedSourceCount: witness.display.sourceOrdinal),
            isNull);
      }
    }
  });

  test(
      'transport is read-only, capped, exact symbol-scoped and retires before admitting',
      () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      expect(request.method, 'GET');
      expect(request.url.host, 'api.binance.com');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      expect(request.headers.keys, isNot(contains('authorization')));
      expect(request.followRedirects, false);
      return http.Response(
          jsonEncode(request.url.path.endsWith('exchangeInfo')
              ? _metadata
              : [_trade(0, 10000), _trade(1, 10021), _trade(2, 10012)]),
          200);
    });
    final data = await BinanceTradeRange.load('BTCUSDT',
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(_time));
    expect(data.trades.length, 2);
    expect(requests.map((r) => r.url.path),
        ['/api/v3/exchangeInfo', '/api/v3/trades']);
    expect(requests.last.url.queryParameters['limit'], '1000');
    await expectLater(
        BinanceTradeRange.load('BTCUSDT', client: client, current: () => false),
        throwsFormatException);
    expect(requests.length, 2);
  });

  test(
      'Renko exact attached trade IDs, multiple boxes and cached-prefix cutoff',
      () {
    final raw = [
      _trade(0, 10003),
      _trade(1, 10653),
      _trade(2, 10404),
      _trade(3, 10403),
      _trade(4, 10912),
    ];
    final snapshot = _snapshot(raw);
    final renko = snapshot.projectRenko(100);
    expect(
        renko.events.map((bar) =>
            (bar.sourceOrdinal, bar.open ~/ 1000000, bar.close ~/ 1000000)),
        [
          (1, 10003, 10103),
          (1, 10103, 10203),
          (1, 10203, 10303),
          (1, 10303, 10403),
          (1, 10403, 10503),
          (1, 10503, 10603),
          (3, 10503, 10403),
          (4, 10503, 10603),
          (4, 10603, 10703),
          (4, 10703, 10803),
          (4, 10803, 10903),
        ]);
    final firstJumpBrick = renko.addressAt(0, revealedSourceCount: 2)!;
    final lastJumpBrick = renko.addressAt(5, revealedSourceCount: 2)!;
    expect(firstJumpBrick.intraSourceOrdinal, 0);
    expect(lastJumpBrick.intraSourceOrdinal, 5);
    expect(firstJumpBrick.sourceUtcMs, lastJumpBrick.sourceUtcMs);
    expect(
        renko.resolve(lastJumpBrick, revealedSourceCount: 2)?.market.id, 1001);
    expect(renko.resolve(lastJumpBrick, revealedSourceCount: 1), isNull);
    expect(snapshot.projectRenko(100, revealedSourceCount: 2).events,
        renko.events.take(6));
  });

  test('independent Renko threshold-walk oracle and fail-closed brick cap', () {
    final rng = Random(777);
    final quotes = <int>[10017];
    for (var i = 1; i < 600; i++) {
      quotes.add(quotes.last + rng.nextInt(93) - 45);
    }
    final snapshot = _snapshot([
      for (final (i, price) in quotes.indexed) _trade(i, price),
    ]);
    for (final box in [10, 17, 35, 100]) {
      var tip = quotes.first, previousTrend = 0;
      final expected = <(int, int, int)>[];
      for (final (i, price) in quotes.indexed.skip(1)) {
        final dir = price.compareTo(tip).sign;
        if (dir == 0) continue;
        final step = dir * box;
        final reversing = previousTrend != 0 && dir != previousTrend;
        var lowerEdge = reversing ? tip + step : tip;
        var upperEdge = lowerEdge + step;
        while (dir > 0 ? price >= upperEdge : price <= upperEdge) {
          expected.add((i, lowerEdge, upperEdge));
          tip = upperEdge;
          previousTrend = dir;
          lowerEdge = upperEdge;
          upperEdge += step;
        }
      }
      final actual = snapshot.projectRenko(box);
      expect(
          actual.events.map(
              (e) => (e.sourceOrdinal, e.open ~/ 1000000, e.close ~/ 1000000)),
          expected);
    }
    final huge = _snapshot([_trade(0, 1000), _trade(1, 100000)]);
    expect(() => huge.projectRenko(1), throwsA(isA<RenkoCapacityException>()));
    expect(huge.projectRenko(100).events.length, 990);
  });

  testWidgets(
      'real selector only opens an admitted trade snapshot and returns to the identical standard chart',
      (t) async {
    const root = Key('range-evidence');
    final evidence = Platform.environment['TRADELAB_RANGE_EVIDENCE'];
    final public = Platform.environment['TRADELAB_RANGE_PUBLIC'];
    BinanceTradeRange snapshot;
    if (public != null) {
      final trades =
          jsonDecode(File('$public/trades.json').readAsStringSync()) as List;
      snapshot = BinanceTradeRange.admit(
          symbol: 'BTCUSDT',
          exchangeInfo:
              jsonDecode(File('$public/exchange.json').readAsStringSync()),
          individualTrades: trades,
          cutoffUtcMs: trades.last['time'] as int);
    } else {
      final data = [
        10000,
        10140,
        10050,
        9950,
        9800,
        9970,
        10040,
        10190,
        9970,
        9860,
        10010
      ];
      snapshot = _snapshot([for (final (i, p) in data.indexed) _trade(i, p)]);
    }
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['RangeEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    var rangeRequests = 0;
    final slow = Completer<BinanceTradeRange>();
    final bars = [
      for (var i = 0; i < 7; i++)
        PineChartCandle(TradeCandle(100, 102, 99, 101), _time + i * 60000,
            _time + (i + 1) * 60000)
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme:
              ThemeData(fontFamily: evidence == null ? null : 'RangeEvidence'),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadRange: (_) async {
              return switch (rangeRequests++) {
                0 => snapshot,
                1 =>
                  throw const FormatException('Simulated unverified response'),
                _ => await slow.future,
              };
            },
            loadMarket: (symbol, interval) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                bars,
                const [],
                null),
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                [],
                const [],
                null),
          )),
        )));
    await t.pumpAndSettle();
    final ordinary = find.byKey(const Key('preview34-canvas-area'));
    final element = t.element(ordinary);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-range'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    final plot = find.byKey(const Key('preview34-binance-range-plot'));
    expect(plot, findsOneWidget);
    expect(ordinary, findsNothing);
    final trace = find.byKey(const Key('preview34-binance-range-trade'));
    final time = find.byKey(const Key('preview34-binance-range-time'));
    final summary = find.byKey(const Key('preview34-binance-range-summary'));
    final before = t.widget<Text>(summary).data;
    final last = snapshot.project(100).events.last;
    expect(t.widget<Text>(trace).data,
        contains('#${snapshot.trades[last.sourceOrdinal].id}:'));
    expect(
        t.widget<Text>(time).data,
        DateTime.fromMillisecondsSinceEpoch(last.utcMs, isUtc: true)
            .toIso8601String());

    if (evidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(evidence).writeAsBytesSync(bytes!);
    }

    final scroll = find.byKey(const Key('preview34-binance-range-scroll'));
    final beforeSelection = t.widget<Text>(trace).data;
    await t.tapAt(t.getTopLeft(scroll) + const Offset(10, 80));
    await t.pumpAndSettle();
    expect(t.widget<Text>(trace).data, isNot(beforeSelection));
    final pinnedTrade = t.widget<Text>(trace).data;
    final pinnedTime = t.widget<Text>(time).data;
    final input = find.byKey(const Key('preview34-binance-range-ticks'));
    final apply = find.byKey(const Key('preview34-binance-range-apply'));
    await t.enterText(input, '0');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, before);
    expect(find.byKey(const Key('preview34-binance-range-invalid')),
        findsOneWidget);
    await t.enterText(input, '٢٠');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, contains('20 ticks'));
    if (trace.evaluate().isNotEmpty) {
      expect(t.widget<Text>(trace).data, pinnedTrade);
      expect(t.widget<Text>(time).data, pinnedTime);
    } else {
      expect(
          find.byKey(
              const Key('preview34-binance-range-inspection-unavailable')),
          findsOneWidget);
    }
    await t.enterText(input, '100');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(trace).data, pinnedTrade);
    expect(t.widget<Text>(time).data, pinnedTime);
    await t.tap(find.byKey(const Key('preview34-binance-range-exit')));
    await t.pumpAndSettle();
    expect(t.element(ordinary), same(element));
    expect(plot, findsNothing);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(plot, findsNothing);
    expect(
        find.text(
            'Binance trade sequence could not be verified. Range was not opened.'),
        findsOneWidget);
    expect(t.element(ordinary), same(element));
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    await t.ensureVisible(tile);
    await t.tap(tile);
    // The worker is held; dismiss the modal without settling its live progress.
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final cancel = find.byKey(const Key('preview34-cancel-trade-snapshot'));
    expect(cancel, findsOneWidget);
    await t.tap(cancel);
    await t.pumpAndSettle();
    expect(find.text('Trade snapshot request canceled.'), findsOneWidget);
    slow.complete(snapshot);
    await t.pumpAndSettle();
    expect(plot, findsNothing);
    expect(t.element(ordinary), same(element));
    expect(find.text('Trade snapshot request canceled.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'Traditional Renko route shows separate brick and actual trade, then restores the ordinary chart',
      (t) async {
    const root = Key('renko-evidence');
    final evidence = Platform.environment['TRADELAB_RENKO_EVIDENCE'];
    final public = Platform.environment['TRADELAB_RANGE_PUBLIC'];
    BinanceTradeRange snapshot;
    if (public != null) {
      final trades =
          jsonDecode(File('$public/trades.json').readAsStringSync()) as List;
      snapshot = BinanceTradeRange.admit(
          symbol: 'BTCUSDT',
          exchangeInfo:
              jsonDecode(File('$public/exchange.json').readAsStringSync()),
          individualTrades: trades,
          cutoffUtcMs: trades.last['time'] as int);
    } else {
      snapshot = _snapshot([
        _trade(0, 10003),
        _trade(1, 10653),
        _trade(2, 10404),
        _trade(3, 10753)
      ]);
    }
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['RangeEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final bars = [
      for (var i = 0; i < 7; i++)
        PineChartCandle(TradeCandle(100, 102, 99, 101), _time + i * 60000,
            _time + (i + 1) * 60000)
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme:
              ThemeData(fontFamily: evidence == null ? null : 'RangeEvidence'),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadRange: (_) async => snapshot,
            loadMarket: (symbol, interval) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                bars,
                const [],
                null),
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                [],
                const [],
                null),
          )),
        )));
    await t.pumpAndSettle();
    final ordinary = find.byKey(const Key('preview34-canvas-area'));
    final element = t.element(ordinary);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-renko'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();

    final plot = find.byKey(const Key('preview34-binance-renko-plot'));
    final trace = find.byKey(const Key('preview34-binance-renko-trade'));
    final close = find.byKey(const Key('preview34-binance-renko-close'));
    final brick = find.byKey(const Key('preview34-binance-renko-brick'));
    expect(find.text('Traditional Renko'), findsOneWidget);
    expect(plot, findsOneWidget);
    expect(ordinary, findsNothing);
    final projected = snapshot.projectRenko(100);
    final last = projected.events.last;
    final trade = snapshot.trades[last.sourceOrdinal];
    expect(t.widget<Text>(trace).data,
        'Market trade #${trade.id}: ${snapshot.formatPrice(trade.priceUnits)}');
    expect(t.widget<Text>(close).data,
        'Synthetic brick close: ${snapshot.formatPrice(last.close)}');

    final scroll = find.byKey(const Key('preview34-binance-renko-scroll'));
    await t.tapAt(t.getTopLeft(scroll) + const Offset(10, 80));
    await t.pumpAndSettle();
    if (public == null) {
      expect(t.widget<Text>(trace).data, 'Market trade #1001: 106.53');
      expect(t.widget<Text>(close).data, 'Synthetic brick close: 101.03');
      expect(t.widget<Text>(brick).data, startsWith('Brick 1 '));
    }
    final time = find.byKey(const Key('preview34-binance-renko-time'));
    final unavailable =
        find.byKey(const Key('preview34-binance-renko-inspection-unavailable'));
    final traceBefore = t.widget<Text>(trace).data;
    final closeBefore = t.widget<Text>(close).data;
    final timeBefore = t.widget<Text>(time).data;
    final input = find.byKey(const Key('preview34-binance-renko-ticks'));
    final apply = find.byKey(const Key('preview34-binance-renko-apply'));
    Future<void> change(String value) async {
      await t.enterText(input, value);
      await t.tap(apply);
      await t.pumpAndSettle();
    }

    await change('٥٠');
    final summary = find.byKey(const Key('preview34-binance-renko-summary'));
    expect(t.widget<Text>(summary).data, contains('50 ticks'));
    if (trace.evaluate().isNotEmpty) {
      expect(t.widget<Text>(trace).data, traceBefore);
      expect(t.widget<Text>(time).data, timeBefore);
    } else {
      expect(unavailable, findsOneWidget);
    }
    if (public == null) {
      await change('300');
      expect(t.widget<Text>(trace).data, traceBefore);
      expect(t.widget<Text>(time).data, timeBefore);
      expect(t.widget<Text>(close).data, 'Synthetic brick close: 106.03');
      await change('700');
      expect(plot, findsOneWidget);
      expect(unavailable, findsOneWidget);
      expect(trace, findsNothing);
    }
    await change('100');
    expect(t.widget<Text>(trace).data, traceBefore);
    expect(t.widget<Text>(close).data, closeBefore);
    expect(t.widget<Text>(time).data, timeBefore);
    if (evidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(evidence).writeAsBytesSync(bytes!);
    }
    await t.tap(find.byKey(const Key('preview34-binance-renko-exit')));
    await t.pumpAndSettle();
    expect(t.element(ordinary), same(element));
    expect(plot, findsNothing);
    expect(t.takeException(), isNull);
  });
  for (final kind in [
    Preview34BinanceTradeKind.range,
    Preview34BinanceTradeKind.renko
  ]) {
    testWidgets(
        '${kind.name} two touches retain the focal event and admitted trade',
        (t) async {
      final cutoff = _time + 39;
      final admitted = _snapshot([
        for (var i = 0; i < 100; i++) _trade(i, i.isEven ? 10003 : 10653),
      ], cutoff);
      expect(admitted.trades, hasLength(80));
      const root = Key('focal-evidence-root');
      final visualDir = Platform.environment['TRADELAB_TRADE_PINCH_EVIDENCE'];
      if (visualDir != null) {
        t.view.physicalSize = const Size(390, 750);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
            .readAsBytesSync();
        await (FontLoader('RangeFocalEvidence')
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
        Directory(visualDir).createSync(recursive: true);
      }
      await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: visualDir == null ? null : 'RangeFocalEvidence'),
          home: Preview34BinanceTradeChart(snapshot: admitted, kind: kind),
        ),
      ));
      await t.pumpAndSettle();

      Future<void> capture(String state) async {
        if (visualDir == null) return;
        final boundary =
            t.renderObject<RenderRepaintBoundary>(find.byKey(root));
        final bytes = await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        File('$visualDir/${kind.name}-$state.png').writeAsBytesSync(bytes!);
      }

      Finder key(String suffix) =>
          find.byKey(Key('preview34-binance-${kind.name}-$suffix'));
      final plot = key('scroll');
      final type = find.byType(Preview34EventAxisPinch);
      Preview34EventAxisPinch view() => t.widget<Preview34EventAxisPinch>(type);
      final scroll = view().controller;
      await t.drag(plot, const Offset(115, 0));
      await t.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      final origin = t.getTopLeft(plot);
      await t.tapAt(origin + const Offset(145, 90));
      await t.pumpAndSettle();
      final raw = t.widget<Text>(key('trade')).data;
      final utc = t.widget<Text>(key('time')).data!;
      expect(DateTime.parse(utc).millisecondsSinceEpoch,
          lessThanOrEqualTo(cutoff));
      final price = t.widget<Text>(key('close')).data;
      int zoom() => view().zoom;
      double slot() {
        final chart = view();
        final width = scroll.position.viewportDimension;
        final step = max(chart.steps[chart.zoom], width / chart.eventCount);
        return (chart.eventCount * step - width - scroll.offset + 145) / step;
      }

      scroll.jumpTo(scroll.position.maxScrollExtent / 2);
      await t.pumpAndSettle();
      final oldZoom = zoom(), prior = slot();
      await capture('before');
      final a =
          await t.startGesture(origin + const Offset(101, 90), pointer: 41);
      final b =
          await t.startGesture(origin + const Offset(189, 90), pointer: 42);
      await t.pump();
      await a.moveTo(origin + const Offset(61, 90));
      await b.moveTo(origin + const Offset(229, 90));
      await t.pumpAndSettle();
      expect(zoom(), greaterThan(oldZoom));
      expect(slot(), closeTo(prior, .35));
      expect(t.widget<Text>(key('trade')).data, raw);
      expect(t.widget<Text>(key('time')).data, utc);
      await capture('after');
      // Reprojection may run while the two fingers remain down. It retires
      // the prior visual scope rather than transferring its ongoing gesture.
      await t.enterText(key('ticks'), '200');
      await t.tap(key('apply'));
      await t.pumpAndSettle();
      final afterApply = zoom();
      await a.moveTo(origin + const Offset(131, 90));
      await b.moveTo(origin + const Offset(159, 90));
      await t.pumpAndSettle();
      await a.up();
      await b.up();
      await t.pumpAndSettle();
      expect(zoom(), afterApply);
      await t.enterText(key('ticks'), '100');
      await t.tap(key('apply'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(key('trade')).data, raw);
      expect(t.widget<Text>(key('time')).data, utc);
      expect(t.widget<Text>(key('close')).data, price);
      final beforeDrag = scroll.offset;
      await t.drag(plot, const Offset(-110, 0));
      await t.pumpAndSettle();
      expect(scroll.offset, lessThan(beforeDrag));
      expect(t.widget<Text>(key('trade')).data, raw);
      expect(t.takeException(), isNull);
    });
  }
}
