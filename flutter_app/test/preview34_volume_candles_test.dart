import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/binance_trade_footprint.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/data/binance_volume_candles.dart';
import 'package:tradelab_flutter/data/binance_witnessed_trade_intervals.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_volume_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const base = 1700000000000;
const meta = {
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

Map<String, Object> trade(int id, int ms, int cents, String qty) => {
      'id': 2000 + id,
      'time': base + ms,
      'price': '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}',
      'qty': qty,
      'isBuyerMaker': id.isOdd,
    };

final fixture = [
  trade(0, 999, 9000, '10000'),
  trade(1, 1000, 10200, '0.12'),
  trade(2, 1000, 10300, '0.003'),
  trade(3, 1300, 10100, '0.0000000000000000000001'),
  trade(4, 1750, 10400, '0.4'),
  trade(5, 1900, 10200, '0.0001'),
  trade(6, 2000, 9900, '0.05'),
  trade(7, 2450, 9900, '0.05'),
  trade(8, 3999, 9901, '0.002'),
  trade(9, 4500, 10000, '10000'),
];

BinanceTradeRange admit(List<Map<String, Object>> raw) =>
    BinanceTradeRange.admit(
        symbol: 'BTCUSDT',
        exchangeInfo: meta,
        individualTrades: raw,
        cutoffUtcMs: base + 100000);

String q(BigInt amount) => BinanceSpotBaseQuantity.label(amount);

void main() {
  test(
      'spot denominations and quote products do not cross symbols or empty intervals',
      () {
    final source = [
      ...fixture.take(8),
      trade(8, 5999, 9901, '0.002'),
      trade(9, 6500, 10000, '10000'),
    ];
    final market = {
      'symbol': 'ETHUSDT',
      'baseAsset': 'ETH',
      'quoteAsset': 'USDT',
      'status': 'TRADING',
      'isSpotTradingAllowed': true,
      'filters': [
        {'filterType': 'PRICE_FILTER', 'tickSize': '0.01000000'}
      ]
    };
    BinanceTradeRange admitEth(Object metadata) => BinanceTradeRange.admit(
        symbol: 'ETHUSDT',
        exchangeInfo: {
          'symbols': [metadata]
        },
        individualTrades: source,
        cutoffUtcMs: base + 100000);
    final eth = admitEth(market);
    expect(eth.assets, (base: 'ETH', quote: 'USDT'));
    expect(admit(source).assets, isNull);
    expect(
        () => admitEth({...market, 'baseAsset': 'BTC'}), throwsFormatException);
    final candles = BinanceVolumeCandles.fromSnapshot(eth, intervalMs: 1000);
    expect(
        BinanceSpotQuoteNotional.label(candles.tape.events.first.quoteNotional),
        '54.1592000000000000000101');
    expect(candles.emptyIntervalsBefore(0), isNull);
    expect(candles.emptyIntervalsBefore(1), isNull);
    expect(candles.emptyIntervalsBefore(2),
        (startUtcMs: base + 3000, endUtcMs: base + 5000, buckets: 2));
    expect(candles.emptyIntervalsBefore(3), isNull);
    final noRight = BinanceVolumeCandles.fromSnapshot(eth,
        intervalMs: 1000, revealedSourceCount: source.length - 1);
    expect(noRight.emptyIntervalsBefore(2), isNull,
        reason: 'an unwitnessed terminal boundary creates no reported gap');
  });

  test(
      'exact OHLCV, ID order at equal UTC, partial edge removal and right visibility',
      () {
    final snapshot = admit(fixture);
    final view = BinanceVolumeCandles.fromSnapshot(snapshot, intervalMs: 1000);
    final candles = view.tape.events;
    expect(
        candles.map((c) => (
              c.interval.startUtcMs - base,
              c.interval.boundaryWitnessOrdinal,
              c.open ~/ 1000000,
              c.high ~/ 1000000,
              c.low ~/ 1000000,
              c.close ~/ 1000000,
              q(c.volume),
              c.trades
            )),
        [
          (1000, 6, 10200, 10400, 10100, 10200, '0.5231000000000000000001', 5),
          (2000, 8, 9900, 9900, 9900, 9900, '0.1', 2),
          (3000, 9, 9901, 9901, 9901, 9901, '0.002', 1),
        ]);
    final address = view.tape.addressAt(0, revealedSourceCount: 7)!;
    expect(view.tape.resolve(address, revealedSourceCount: 6), isNull);
    expect(view.tape.resolve(address, revealedSourceCount: 7)?.market.id, 2006);
    expect(view.sourceTrades(address, revealedSourceCount: 7).map((t) => t.id),
        [2001, 2002, 2003, 2004, 2005]);
    expect(() => view.sourceTrades(address, revealedSourceCount: 6),
        throwsFormatException);
    final other = BinanceVolumeCandles.fromSnapshot(snapshot, intervalMs: 500);
    expect(() => other.sourceTrades(address, revealedSourceCount: 7),
        throwsFormatException);

    expect(() => admit([fixture.first, fixture[2]]), throwsFormatException);
  });

  test('previous-close direction, gap guard, and exact duration trade map', () {
    final snapshot = admit(fixture);
    final second =
        BinanceVolumeCandles.fromSnapshot(snapshot, intervalMs: 1000);
    final half = BinanceVolumeCandles.fromSnapshot(snapshot, intervalMs: 500);
    final bars = second.tape.events;
    expect(second.eventContainingTrade(0), isNull);
    expect(second.eventContainingTrade(5), 0);
    expect(second.eventContainingTrade(6),
        1); // right witness of first is not part of first
    expect(half.eventContainingTrade(5), isNotNull);
    final containing = half.tape.events[half.eventContainingTrade(5)!].interval;
    expect(containing.startUtcMs, base + 1500);
    expect(containing.lastTradeOrdinal, 5);
    expect(
        BinanceVolumeCandles.rises(bars[1], bars.first, previousClose: false),
        isTrue);
    expect(BinanceVolumeCandles.rises(bars[1], bars.first, previousClose: true),
        isFalse);
    expect(
        BinanceVolumeCandles.rises(bars.last, bars.first, previousClose: true),
        isTrue);
  });

  test('independent batch OHLCV oracle and monotonic exact volume width', () {
    final rng = Random(1047);
    final raw = <Map<String, Object>>[];
    final independent = <({int time, int price, int amount})>[];
    var ms = 100;
    for (var i = 0; i < 850; i++) {
      ms += rng.nextInt(39);
      final cents = 18800 + rng.nextInt(170);
      final micros = 1 + rng.nextInt(600000);
      raw.add(trade(i, ms, cents, '0.${micros.toString().padLeft(6, '0')}'));
      independent.add((time: ms, price: cents, amount: micros));
    }
    final source = admit(raw);
    String microLabel(int micros) => (micros / 1000000)
        .toStringAsFixed(6)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    for (final interval in BinanceWitnessedTradeIntervals.supported) {
      final expected = <(int, int, int, int, int, String)>[];
      for (var start = interval;
          start + interval <= independent.last.time;
          start += interval) {
        final members = independent
            .where((r) => r.time >= start && r.time < start + interval)
            .toList();
        if (members.isEmpty) continue;
        final prices = members.map((p) => p.price).toList()..sort();
        expected.add((
          start,
          members.first.price,
          prices.last,
          prices.first,
          members.last.price,
          microLabel(members.fold(0, (n, e) => n + e.amount))
        ));
      }
      final view =
          BinanceVolumeCandles.fromSnapshot(source, intervalMs: interval);
      expect(
          view.tape.events.map((c) => (
                c.interval.startUtcMs - base,
                c.open ~/ 1000000,
                c.high ~/ 1000000,
                c.low ~/ 1000000,
                c.close ~/ 1000000,
                q(c.volume)
              )),
          expected);
      for (final cut in [0, 4, 16, 122, 250, 612, 850]) {
        final prefix = BinanceVolumeCandles.fromSnapshot(source,
            intervalMs: interval, revealedSourceCount: cut);
        expect(
            prefix.tape.events,
            view.tape.events
                .where((e) => e.interval.boundaryWitnessOrdinal < cut));
      }
    }
    final huge = BigInt.from(10).pow(38);
    expect(BinanceVolumeCandles.bodyWidthFraction(BigInt.zero, huge), .18);
    expect(BinanceVolumeCandles.bodyWidthFraction(huge, huge),
        closeTo(.86, 1e-12));
    expect(BinanceVolumeCandles.bodyWidthFraction(huge ~/ BigInt.two, huge),
        closeTo(.52, 1e-12));
    expect(
        () => BinanceVolumeCandles.bodyWidthFraction(huge + BigInt.one, huge),
        throwsArgumentError);
  });

  testWidgets(
      'actual type opens supported candle widths, exact receipts; empty times do not invent candles',
      (t) async {
    const root = Key('volume-evidence');
    final evidence = Platform.environment['TRADELAB_VOLUME_EVIDENCE'];
    final sourceEvidence = Platform.environment['TRADELAB_VOLUME_SOURCE_EVIDENCE'];
    final public = Platform.environment['TRADELAB_RANGE_PUBLIC'];
    BinanceTradeRange snapshot;
    if (public != null) {
      final list =
          jsonDecode(File('$public/trades.json').readAsStringSync()) as List;
      snapshot = BinanceTradeRange.admit(
          symbol: 'BTCUSDT',
          exchangeInfo:
              jsonDecode(File('$public/exchange.json').readAsStringSync()),
          individualTrades: list,
          cutoffUtcMs: list.last['time'] as int);
    } else {
      snapshot = admit(fixture);
    }
    t.view.physicalSize = const Size(360, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null || sourceEvidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['VolumeEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final bars = [
      for (var i = 0; i < 7; i++)
        PineChartCandle(TradeCandle(100, 102, 99, 101), base + i * 60000,
            base + (i + 1) * 60000)
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme:
              ThemeData(fontFamily: evidence == null && sourceEvidence == null
                  ? null : 'VolumeEvidence'),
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
    final original = t.element(ordinary);
    final rawRoute = ModalRoute.of(original);
    final inline = find.byKey(const Key('preview34-inline-binance-trades'));
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-volumeCandles'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(ordinary, findsNothing);
    expect(
        t.element(find.byKey(const Key('preview34-canvas-area'),
            skipOffstage: false)),
        same(original));
    expect(ModalRoute.of(t.element(inline)), same(rawRoute));
    final plot = find.byKey(const Key('preview34-binance-volume-plot'));
    final total = find.byKey(const Key('preview34-binance-volume-selected'));
    final witness = find.byKey(const Key('preview34-binance-volume-witness'));
    expect(plot, findsOneWidget);
    final candles =
        BinanceVolumeCandles.fromSnapshot(snapshot, intervalMs: 1000)
            .tape
            .events;
    final last = candles.last;
    final footprint = BinanceTradeFootprint.fromSnapshot(snapshot,
            intervalMs: 1000, ticksPerLevel: 100)
        .tape
        .events;
    expect(footprint.length, candles.length);
    for (var i = 0; i < candles.length; i++) {
      expect(footprint[i].startUtcMs, candles[i].interval.startUtcMs);
      expect(footprint[i].boundaryWitnessOrdinal,
          candles[i].interval.boundaryWitnessOrdinal);
      expect(footprint[i].buy + footprint[i].sell, candles[i].volume);
      expect(footprint[i].trades, candles[i].trades);
    }
    expect(
        t
            .widget<Text>(find.byKey(const Key('preview34-binance-volume-utc')))
            .data,
        DateTime.fromMillisecondsSinceEpoch(last.interval.startUtcMs,
                isUtc: true)
            .toIso8601String());
    expect(t.widget<Text>(total).data,
        'Base volume: ${q(last.volume)} · ${last.trades} trades');
    expect(
        t.widget<Text>(witness).data,
        contains(
            'right witness #${snapshot.trades[last.interval.boundaryWitnessOrdinal].id}'));
    final color = find.byKey(const Key('preview34-binance-volume-color'));
    final width = find.byKey(const Key('preview34-binance-volume-width'));
    final oldPainter = t.widget<CustomPaint>(plot).painter!;
    await t.tap(color);
    await t.pumpAndSettle();
    expect(find.text('Color: previous close'), findsOneWidget);
    expect(
        t.widget<CustomPaint>(plot).painter!.shouldRepaint(oldPainter), isTrue);
    await t.tap(width);
    await t.pumpAndSettle();
    expect(find.text('Width: snapshot peak'), findsOneWidget);
    expect(t.widget<Text>(total).data,
        'Base volume: ${q(last.volume)} · ${last.trades} trades');
    Future<void> capture(String output) async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return data.buffer
              .asUint8List(data.offsetInBytes, data.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(output).writeAsBytesSync(bytes!);
    }
    if (evidence != null) await capture(evidence);

    final sourceButton =
        find.byKey(const Key('preview34-binance-volume-toggle-source'));
    final sourceList =
        find.byKey(const Key('preview34-binance-volume-source-rows'));
    final sourceCount =
        find.byKey(const Key('preview34-binance-volume-source-count'));
    expect(sourceList, findsNothing);
    await t.ensureVisible(sourceButton);
    await t.tap(sourceButton);
    await t.pumpAndSettle();
    expect(t.widget<Text>(sourceCount).data,
        '${last.trades} original trades in the interval; excludes the closing witness.');
    final firstPrint = snapshot.trades[last.interval.firstTradeOrdinal];
    final boundaryPrint = snapshot.trades[last.interval.boundaryWitnessOrdinal];
    expect(
        find.byKey(
            Key('preview34-binance-volume-source-trade-${firstPrint.id}')),
        findsOneWidget);
    expect(
        find.byKey(
            Key('preview34-binance-volume-source-trade-${boundaryPrint.id}')),
        findsNothing);
    expect(
        find.text(
            DateTime.fromMillisecondsSinceEpoch(firstPrint.utcMs, isUtc: true)
                .toIso8601String()),
        findsWidgets);
    expect(find.textContaining(firstPrint.quantity), findsWidgets);
    if (sourceEvidence != null) {
      await t.ensureVisible(sourceCount);
      await t.pumpAndSettle();
      await capture(sourceEvidence);
    }
    final originalViewport = find
        .ancestor(
            of: sourceButton, matching: find.byType(SingleChildScrollView))
        .first;
    final outer = find
        .descendant(of: originalViewport, matching: find.byType(Scrollable))
        .first;
    t.state<ScrollableState>(outer).position.jumpTo(0);
    await t.pumpAndSettle();
    final scroll = find.byKey(const Key('preview34-binance-volume-scroll'));
    await t.tapAt(t.getTopLeft(scroll) + const Offset(10, 70));
    await t.pumpAndSettle();
    expect(sourceList, findsNothing,
        reason: 'selecting a different candle retires the old receipt');
    expect(t.widget<Text>(total).data,
        isNot('Base volume: ${q(last.volume)} · ${last.trades} trades'));

    if (public != null) {
      expect(find.text('Width and volume use BTC; prices use USDT.'),
          findsOneWidget);
      expect(find.byKey(const Key('preview34-binance-volume-quote-notional')),
          findsOneWidget);
    }
    if (public == null) {
      // First full second contains raw trade #2005 at 1900 ms. The new
      // right witness need not be the same candle object or source index.
      expect(t.widget<Text>(witness).data, contains('2005'));
      final half =
          find.byKey(const Key('preview34-binance-volume-duration-500'));
      await t.tap(half);
      await t.pumpAndSettle();
      expect(t.widget<Text>(witness).data, contains('2005'));
      final time = find.byKey(const Key('preview34-binance-volume-utc'));
      expect(
          t.widget<Text>(time).data,
          DateTime.fromMillisecondsSinceEpoch(base + 1500, isUtc: true)
              .toIso8601String());
    }
    await t
        .tap(find.byKey(const Key('preview34-binance-volume-duration-10000')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-binance-volume-empty')),
        findsOneWidget);
    expect(plot, findsNothing);
    if (public == null) {
      final seconds =
          find.byKey(const Key('preview34-binance-volume-duration-1000'));
      await t.tap(seconds);
      await t.pumpAndSettle();
      expect(t.widget<Text>(witness).data, contains('2005'));
      expect(find.text('Color: previous close'), findsOneWidget);
      expect(find.text('Width: snapshot peak'), findsOneWidget);
    }
    await t.tap(find.byKey(const Key('preview34-binance-volume-exit')));
    await t.pumpAndSettle();
    expect(t.element(ordinary), same(original));
    expect(t.takeException(), isNull);
  });
  testWidgets('an earlier exact source print anchors duration regrouping',
      (t) async {
    final snapshot = BinanceTradeRange.admit(
      symbol: 'BTCUSDT',
      exchangeInfo: meta,
      cutoffUtcMs: base + 4000,
      individualTrades: [
        for (final (i, offset)
            in [990, 1010, 1300, 1780, 2010, 2010, 2280, 2780, 3010].indexed)
          trade(i, offset, 10000 + i, '0.01'),
      ],
    );
    t.view.physicalSize = const Size(390, 820);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        home: Preview34VolumeCandles(snapshot: snapshot)));
    await t.pumpAndSettle();
    Finder node(String part) => find.byKey(Key('preview34-binance-volume-$part'));
    Future<void> tap(String part) async {
      final target = node(part);
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    expect(t.widget<Text>(node('witness')).data,
        'Trades #2004–2007 · right witness #2008');
    await tap('witness-previous');
    expect(t.widget<Text>(node('witness')).data,
        'Trades #2001–2003 · right witness #2004');
    await tap('witness-next');
    expect(t.widget<Text>(node('witness')).data,
        'Trades #2004–2007 · right witness #2008');
    await tap('toggle-source');
    expect(node('source-trade-2008'), findsNothing);
    await tap('source-trade-2005');
    expect(t.widget<Text>(node('duration-anchor')).data,
        'Duration anchor: trade #2005');

    await tap('duration-250');
    expect(t.widget<Text>(node('witness')).data,
        'Trades #2004–2005 · right witness #2006');
    expect(t.widget<Text>(node('duration-anchor')).data,
        'Duration anchor: trade #2005');
    await tap('duration-10000');
    expect(node('witness'), findsNothing);
    expect(node('duration-anchor'), findsNothing);
    await tap('duration-250');
    expect(t.widget<Text>(node('duration-anchor')).data,
        'Duration anchor: trade #2005');
  });

  final frozenMarket = Platform.environment['TRADELAB_RANGE_PUBLIC'];
  for (final realReceipt in [false, true]) {
    testWidgets(
        '${realReceipt ? 'public' : 'controlled'} Volume Candles pinch retains its market witness',
        (t) async {
      final rows = realReceipt
          ? jsonDecode(File('$frozenMarket/trades.json').readAsStringSync())
              as List
          : [
              for (var i = 0; i < 200; i++)
                trade(i, i * 250 + (i % 2 == 0 ? 10 : 20), 10500 + i % 30,
                    '0.01'),
            ];
      final exchange = realReceipt
          ? jsonDecode(File('$frozenMarket/exchange.json').readAsStringSync())
          : {
              'symbols': [
                {
                  ...meta['symbols']!.single,
                  'baseAsset': 'BTC',
                  'quoteAsset': 'USDT'
                }
              ]
            };
      final snapshot = BinanceTradeRange.admit(
          symbol: 'BTCUSDT',
          exchangeInfo: exchange,
          individualTrades: rows,
          cutoffUtcMs: rows.last['time'] as int);
      expect(snapshot.trades, hasLength(realReceipt ? 1000 : 200));
      t.view.physicalSize = const Size(390, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final evidence = realReceipt
          ? Platform.environment['TRADELAB_VOLUME_PINCH_EVIDENCE']
          : null;
      if (evidence != null) {
        final bytes =
            File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
                .readAsBytesSync();
        for (final font in ['VolumePinchEvidence', 'sans-serif']) {
          await (FontLoader(font)
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
      }
      // Flutter widget tests otherwise use Ahem for font families not
      // explicitly registered; supply the bundled icon when capturing.
      final sdk = Platform.environment['FLUTTER_ROOT'];
      if (evidence != null && sdk != null) {
        final font = File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
        if (font.existsSync()) {
          await (FontLoader('MaterialIcons')
                ..addFont(
                    Future.value(ByteData.sublistView(font.readAsBytesSync()))))
              .load();
        }
      }
      const root = Key('volume-pinch-root');
      await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: evidence == null ? null : 'VolumePinchEvidence'),
          home: Preview34VolumeCandles(snapshot: snapshot),
        ),
      ));
      await t.pumpAndSettle();
      Finder node(String suffix) =>
          find.byKey(Key('preview34-binance-volume-$suffix'));
      await t.tap(node('duration-250'));
      await t.pumpAndSettle();
      final plot = node('scroll');
      final pinch = find.byType(Preview34EventAxisPinch);
      Preview34EventAxisPinch mode() =>
          t.widget<Preview34EventAxisPinch>(pinch);
      final scroll = mode().controller;
      expect(scroll.position.maxScrollExtent, greaterThan(120));
      scroll.jumpTo(scroll.position.maxScrollExtent / 2);
      await t.pumpAndSettle();
      final origin = t.getTopLeft(plot);
      const focus = 145.0;
      await t.tapAt(origin + const Offset(focus, 90));
      await t.pumpAndSettle();
      String? read(String key) => t.widget<Text>(node(key)).data;
      final utc = read('utc');
      final witness = read('witness');
      final notional = read('quote-notional');
      final ohlc = read('ohlc');
      final previousZoom = mode().zoom;
      double focalSlot() {
        final view = mode();
        final width = scroll.position.viewportDimension;
        final step = max(view.steps[view.zoom], width / view.eventCount);
        return (view.eventCount * step - width - scroll.offset + focus) / step;
      }

      final before = focalSlot();

      Future<void> capture(String suffix) async {
        if (evidence == null) return;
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
        File('$evidence-$suffix.png').writeAsBytesSync(bytes!);
      }

      await capture('before');
      final a =
          await t.startGesture(origin + const Offset(101, 90), pointer: 48);
      final b =
          await t.startGesture(origin + const Offset(189, 90), pointer: 49);
      await t.pump();
      await a.moveTo(origin + const Offset(61, 90));
      await b.moveTo(origin + const Offset(229, 90));
      await t.pumpAndSettle();
      expect(mode().zoom, greaterThan(previousZoom));
      expect(focalSlot(), closeTo(before, .35));
      expect(
          (read('utc'), read('witness'), read('quote-notional'), read('ohlc')),
          (utc, witness, notional, ohlc));
      await a.up();
      await b.up();
      await t.pumpAndSettle();
      await capture('after');
      final offset = scroll.offset;
      await t.drag(plot, const Offset(-100, 0));
      await t.pumpAndSettle();
      expect(scroll.offset, lessThan(offset));
      expect(read('witness'), witness);
      final latest = node('latest');
      final sameZoom = mode().zoom;
      expect(t.widget<PreviewAction>(latest).onPressed, isNotNull);
      await t.tap(latest);
      await t.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(mode().zoom, sameZoom);
      expect(
          (read('utc'), read('witness'), read('quote-notional'), read('ohlc')),
          (utc, witness, notional, ohlc));
      final dynamic painter = t.widget<CustomPaint>(node('plot')).painter;
      expect(painter.end, mode().eventCount);
      expect(t.widget<PreviewAction>(latest).onPressed, isNull);
      await capture('latest');
      expect(t.takeException(), isNull);
    }, skip: realReceipt && frozenMarket == null);
  }
}
