import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/binance_trade_footprint.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/data/binance_witnessed_trade_intervals.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_binance_footprint.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const _base = 1700000000000;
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

Map<String, Object> _trade(
        int id, int ms, int cents, String qty, bool buyerMaker) =>
    {
      'id': 1000 + id,
      'time': _base + ms,
      'price': '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}',
      'qty': qty,
      'isBuyerMaker': buyerMaker,
    };

final _fixture = [
  _trade(0, 0, 10001, '999.0', false),
  _trade(1, 999, 10001, '1.0', true),
  _trade(2, 1000, 10001, '0.10000001', true),
  _trade(3, 1000, 10001, '0.20000002', false),
  _trade(4, 1750, 10005, '0.0000000000000000000001', true),
  _trade(5, 1999, 10003, '99999999999999999.123456', false),
  _trade(6, 2000, 10008, '0.25', false),
  _trade(7, 2334, 10006, '0.9', true),
  _trade(8, 3000, 10001, '1000.0', true),
  _trade(9, 3337, 10003, '500.0', false),
];

BinanceTradeRange _admit(List<Map<String, Object>> raw) =>
    BinanceTradeRange.admit(
        symbol: 'BTCUSDT',
        exchangeInfo: _metadata,
        individualTrades: raw,
        cutoffUtcMs: _base + 100000);

String qty(BigInt value) => BinanceTradeFootprint.quantityLabel(value);

void main() {
  test(
      'aggressor side, exact decimal sums, strict coverage and causal right witness',
      () {
    final snapshot = _admit(_fixture);
    final view = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 1000, ticksPerLevel: 1);
    expect(view.tape.events.length, 2);
    final first = view.tape.events.first;
    expect((first.startUtcMs, first.endUtcMs, first.trades),
        (_base + 1000, _base + 2000, 4));
    expect(qty(first.buy), '99999999999999999.32345602');
    expect(qty(first.sell), '0.1000000100000000000001');
    expect(qty(first.delta), '99999999999999999.2234560099999999999999');
    expect(
        first.levels.map((l) => (
              snapshot.formatPrice(l.priceFloor),
              qty(l.buy),
              qty(l.sell),
              l.buyTrades,
              l.sellTrades
            )),
        [
          ('100.05', '0', '0.0000000000000000000001', 0, 1),
          ('100.03', '99999999999999999.123456', '0', 1, 0),
          ('100.01', '0.20000002', '0.10000001', 1, 1),
        ]);
    final address = view.tape.addressAt(0, revealedSourceCount: 7)!;
    expect(view.tape.resolve(address, revealedSourceCount: 6), isNull);
    expect(view.tape.resolve(address, revealedSourceCount: 7)?.market.id, 1006);
    expect(qty(view.tape.events.last.delta), '-0.65');
    expect(snapshot.trades[2].buyerMaker, true);
    expect(() => _admit([_fixture.first, _fixture[2]]), throwsFormatException);
  });

  test(
      'fixed profile sums exact independent witnessed prints, never future or gaps',
      () {
    final view = BinanceTradeFootprint.fromSnapshot(_admit(_fixture),
        intervalMs: 1000, ticksPerLevel: 1);
    final a = view.tape.addressAt(0, revealedSourceCount: 9)!;
    final b = view.tape.addressAt(1, revealedSourceCount: 9)!;
    expect(view.volumeProfile(a, b, revealedSourceCount: 8), isNull);
    final profile = view.volumeProfile(b, a, revealedSourceCount: 9)!;
    expect((profile.startUtcMs, profile.endUtcMs, profile.trades),
        (_base + 1000, _base + 3000, 6));
    expect(qty(profile.buy), '99999999999999999.57345602');
    expect(qty(profile.sell), '1.0000000100000000000001');
    expect(profile.pointOfControl.priceFloor, view.tape.source[5].priceUnits);
    expect(profile.levels.length, 5);
    final gapped = BinanceTradeFootprint.fromSnapshot(
        _admit([
          for (var i = 0; i < 4; i++)
            _trade(i, [0, 1000, 3000, 4000][i], 10001, '1', false),
        ]),
        intervalMs: 1000,
        ticksPerLevel: 1);
    expect(
        gapped.volumeProfile(gapped.tape.addressAt(0, revealedSourceCount: 4)!,
            gapped.tape.addressAt(1, revealedSourceCount: 4)!,
            revealedSourceCount: 4),
        isNull);
  });

  testWidgets('Footprint opens exact marked Volume Profile from chart data',
      (t) async {
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final snapshot = _admit([
      _trade(0, 0, 10001, '99', false),
      _trade(1, 1000, 10001, '2', false),
      _trade(2, 1100, 10041, '3', true),
      _trade(3, 2000, 10001, '4', false),
      _trade(4, 2100, 10041, '5', true),
      _trade(5, 3000, 10001, '999', false),
    ]);
    const root = Key('footprint-profile-evidence');
    await t.pumpWidget(RepaintBoundary(
      key: root,
      child: MaterialApp(home: Preview34BinanceFootprint(snapshot: snapshot)),
    ));
    await t.pumpAndSettle();
    Future<void> tap(String name) async {
      final target = find.byKey(Key(name));
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('footprint-profile-start');
    await tap('preview34-binance-footprint-interval-0');
    await tap('footprint-profile-open');
    expect(find.byKey(const Key('footprint-profile-title')), findsOneWidget);
    expect(find.text('Buy 6 · Sell 8'), findsOneWidget);
    expect(find.text('Range volume delta  -2'), findsOneWidget);
    expect(find.textContaining('· POC'), findsOneWidget);
    final output = Platform.environment['TRADELAB_PROFILE_EVIDENCE'];
    if (output != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return bytes!.buffer.asUint8List();
      });
      File(output).writeAsBytesSync(bytes!);
    }
  });

  final profilePublic = Platform.environment['TRADELAB_PROFILE_PUBLIC'];
  testWidgets(
      'fixed-range Profile matches independent actual public trade totals',
      (t) async {
    final trades =
        jsonDecode(File('$profilePublic/trades.json').readAsStringSync())
            as List;
    final receipt = jsonDecode(
        File('$profilePublic/profile-oracle.json').readAsStringSync()) as Map;
    final snapshot = BinanceTradeRange.admit(
      symbol: 'BTCUSDT',
      exchangeInfo:
          jsonDecode(File('$profilePublic/exchange.json').readAsStringSync()),
      individualTrades: trades,
      cutoffUtcMs: trades.last['time'] as int,
    );
    const root = Key('public-footprint-profile');
    final font = Platform.environment['QUANT_EN_FONT'];
    if (font != null) {
      final bytes = File(font).readAsBytesSync();
      await (FontLoader('FootprintProfileEvidence')
            ..addFont(Future.value(ByteData.sublistView(bytes))))
          .load();
    }
    await t.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          theme: preview34Theme(Brightness.dark,
              fontFamily: font == null ? null : 'FootprintProfileEvidence'),
          home: Preview34BinanceFootprint(snapshot: snapshot),
        )));
    await t.pumpAndSettle();
    Future<void> tap(String name) async {
      final target = find.byKey(Key(name));
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    for (var i = 0; i < (receipt['fromLatest'] as int); i++) {
      await tap('preview34-binance-footprint-previous');
    }
    await tap('footprint-profile-start');
    for (var i = 0; i < (receipt['steps'] as int); i++) {
      await tap('preview34-binance-footprint-previous');
    }
    await tap('footprint-profile-open');
    expect(find.byKey(const Key('footprint-profile-title')), findsOneWidget);
    expect(find.text('Buy ${receipt['buy']} · Sell ${receipt['sell']}'),
        findsOneWidget);
    expect(find.text("BINANCE:BTCUSDT · ${receipt['count']} prints"),
        findsOneWidget);
    final poc =
        t.widget<Text>(find.byKey(const Key('footprint-profile-poc-summary')));
    expect(poc.data, startsWith('POC: ${receipt['poc']} · '));
    final start = DateTime.fromMillisecondsSinceEpoch(receipt['start'] as int,
        isUtc: true);
    final end =
        DateTime.fromMillisecondsSinceEpoch(receipt['end'] as int, isUtc: true);
    expect(find.text('${start.toIso8601String()}\n${end.toIso8601String()}'),
        findsOneWidget);
    final output = Platform.environment['TRADELAB_PROFILE_EVIDENCE'];
    if (output != null) {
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
  }, skip: profilePublic == null);

  test('closed cumulative delta is exact, projection-scoped and causal', () {
    final snapshot = _admit(_fixture);
    for (final ticks in [1, 20, 1000]) {
      final view = BinanceTradeFootprint.fromSnapshot(snapshot,
          intervalMs: 1000, ticksPerLevel: ticks);
      final first = view.tape.addressAt(0, revealedSourceCount: 7)!;
      final last = view.tape.addressAt(1, revealedSourceCount: 9)!;
      expect(view.cumulativeDelta(last, revealedSourceCount: 8), isNull);
      final full = view.cumulativeDelta(last, revealedSourceCount: 9)!;
      expect((
        full.intervals,
        full.firstTradeOrdinal,
        full.lastTradeOrdinal,
        full.boundaryWitnessOrdinal
      ), (
        2,
        2,
        7,
        8
      ));
      expect(qty(full.delta), '99999999999999998.5734560099999999999999');
      expect(qty(full.buy), '99999999999999999.57345602');
      expect(qty(full.sell), '1.0000000100000000000001');
      final prior = view.cumulativeDelta(first, revealedSourceCount: 7)!;
      expect(qty(prior.delta), '99999999999999999.2234560099999999999999');
      expect(full.resetAfterGap, isFalse);
      expect(view.cumulativeDelta(last, revealedSourceCount: 8), isNull);
      expect(view.cumulativeDelta(first, revealedSourceCount: 6), isNull);
      expect(view.cumulativeDelta(first, revealedSourceCount: 7), prior);
      expect(view.cumulativeDelta(first, revealedSourceCount: 10), prior);
      expect(view.cumulativeDelta(last, revealedSourceCount: 10), full);
      final retired = BinanceTradeFootprint.fromSnapshot(snapshot,
          intervalMs: 500, ticksPerLevel: ticks);
      expect(retired.cumulativeDelta(last, revealedSourceCount: 10), isNull);
    }
  });

  test('cursor walk preserves exact totals through gaps, rewinds and hidden witnesses', () {
    final raw = [
      _trade(0, 0, 10001, '999', true),
      for (var i = 1; i <= 80; i++)
        _trade(i, (i + (i - 1) ~/ 20) * 1000, 10001, '$i', i.isEven),
      _trade(81, 84000, 10001, '999', false),
    ];
    final view = BinanceTradeFootprint.fromSnapshot(_admit(raw),
        intervalMs: 1000, ticksPerLevel: 20);
    final walk = List.generate(80, (i) => i);
    for (final i in [...walk, ...walk.reversed, 0, 17, 22, 39, 40, 79, 79]) {
      final address = view.tape.addressAt(i, revealedSourceCount: raw.length)!;
      final start = i ~/ 20 * 20;
      var buys = 0, sells = 0;
      for (var j = start + 1; j <= i + 1; j++) {
        if (j.isEven) {
          sells += j;
        } else {
          buys += j;
        }
      }
      final result = view.cumulativeDelta(address, revealedSourceCount: i + 3)!;
      expect((result.firstTradeOrdinal, result.lastTradeOrdinal, result.intervals,
          result.resetAfterGap), (start + 1, i + 1, i - start + 1, start > 0));
      expect((qty(result.buy), qty(result.sell), qty(result.delta)),
          ('$buys', '$sells', '${buys - sells}'));
      expect(view.cumulativeDelta(address, revealedSourceCount: i + 2), isNull);
    }
  });

  test('an omitted time bucket starts a new cumulative delta run', () {
    final snapshot = _admit([
      _trade(0, 999, 10001, '999', false),
      _trade(1, 1000, 10001, '3.2', false),
      _trade(2, 3000, 10001, '0.2', true),
      _trade(3, 4000, 10001, '0.7', false),
      _trade(4, 5000, 10001, '888', false),
    ]);
    final view = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 1000, ticksPerLevel: 20);
    final afterGap = view.tape.addressAt(1, revealedSourceCount: 5)!;
    final last = view.tape.addressAt(2, revealedSourceCount: 5)!;
    final reset = view.cumulativeDelta(afterGap, revealedSourceCount: 5)!;
    final next = view.cumulativeDelta(last, revealedSourceCount: 5)!;
    expect((reset.intervals, reset.firstTradeOrdinal, qty(reset.delta)),
        (1, 2, '-0.2'));
    expect((next.intervals, next.firstTradeOrdinal, qty(next.delta)),
        (2, 2, '0.5'));
    expect((reset.resetAfterGap, next.resetAfterGap), (true, true));
    expect(view.tape.addressAt(2, revealedSourceCount: 4), isNull);
    final unknownSide = Map<String, Object>.of(_fixture[2])
      ..remove('isBuyerMaker');
    final wrongType = Map<String, Object>.of(_fixture[2])
      ..['isBuyerMaker'] = 'false';
    for (final trade in [unknownSide, wrongType]) {
      final raw = List<Map<String, Object>>.of(_fixture)..[2] = trade;
      expect(() => _admit(raw), throwsFormatException);
    }
  });

  test('auction status uses exact extremes, not their pooled display band', () {
    final snapshot = _admit(_fixture);
    for (final ticks in [1, 20, 1000]) {
      final data = BinanceTradeFootprint.fromSnapshot(snapshot,
          intervalMs: 1000, ticksPerLevel: ticks);
      final first = data.tape.events.first.auctionEdges!;
      expect(snapshot.formatPrice(first.high), '100.05');
      expect(snapshot.formatPrice(first.low), '100.01');
      expect(qty(first.sellAtHigh), '0.0000000000000000000001');
      expect(qty(first.buyAtLow), '0.20000002');
      final second = data.tape.events.last.auctionEdges!;
      expect(second.sellAtHigh, BigInt.zero);
      expect(second.buyAtLow, BigInt.zero);
    }
    final beforeRightWitness = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 1000, ticksPerLevel: 20, revealedSourceCount: 6);
    expect(beforeRightWitness.tape.events, isEmpty);
    final flat = _admit([
      _trade(0, 999, 10001, '3', false),
      _trade(1, 1000, 10001, '1', true),
      _trade(2, 1100, 10001, '2', false),
      _trade(3, 2000, 10001, '3', true),
    ]);
    expect(
        BinanceTradeFootprint.fromSnapshot(flat,
                intervalMs: 1000, ticksPerLevel: 20)
            .tape
            .events
            .single
            .auctionEdges,
        isNull);
  });

  test('diagonal imbalance compares only adjacent witnessed positive sides',
      () {
    final snapshot = _admit([
      _trade(0, 999, 10001, '200', false),
      _trade(1, 1100, 10001, '3', true),
      _trade(2, 1200, 10101, '9', false),
      _trade(3, 1300, 10101, '9', true),
      _trade(4, 1400, 10201, '1', false),
      _trade(5, 1500, 10501, '1000', false),
      _trade(6, 1600, 10601, '1000', false),
      _trade(7, 2000, 10101, '200', true),
    ]);
    final event = BinanceTradeFootprint.fromSnapshot(snapshot,
            intervalMs: 1000, ticksPerLevel: 100)
        .tape
        .events
        .single;
    Map<String, FootprintImbalance> get(int pct) => {
          for (final entry in footprintDiagonalImbalances(event,
                  tickUnits: snapshot.tickUnits, thresholdPercent: pct)
              .entries)
            snapshot.formatPrice(entry.key): entry.value,
        };
    expect(get(300), {'101': (buy: false, sell: true)});
    expect(get(200), {'101': (buy: true, sell: true)});
    expect(get(1000), isEmpty);
    expect(() => get(0), throwsRangeError);
  });

  test('band drilldown keeps same-time ID order and requires right boundary',
      () {
    final snapshot = _admit(_fixture);
    final view = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 1000, ticksPerLevel: 1);
    final first = view.tape.events.first;
    final split = first.levels.last;
    final address =
        view.tape.addressAt(0, revealedSourceCount: snapshot.trades.length)!;
    final prints = view.intervalTrades(address, revealedSourceCount: 7);
    expect(prints.map((p) => p.id), [1002, 1003, 1004, 1005]);
    expect(prints.first.utcMs, prints[1].utcMs);
    expect(() => prints.clear(), throwsUnsupportedError);
    expect(() => view.intervalTrades(address, revealedSourceCount: 6),
        throwsFormatException);
    expect(view.intervalTrades(address, revealedSourceCount: snapshot.trades.length)
        .map((p) => p.id), [1002, 1003, 1004, 1005]);
    final shown = view.bandTrades(address, split,
        revealedSourceCount: snapshot.trades.length);
    expect(shown.map((trade) => trade.id), [1002, 1003]);
    expect(shown.first.utcMs, shown.last.utcMs);
    expect(shown.map((trade) => trade.quantity), ['0.10000001', '0.20000002']);
    expect(() => view.bandTrades(address, split, revealedSourceCount: 6),
        throwsFormatException);
    final another = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 1000, ticksPerLevel: 1);
    expect(() => another.intervalTrades(address, revealedSourceCount: 10),
        throwsFormatException);
    expect(
        () => another.bandTrades(address, split,
            revealedSourceCount: snapshot.trades.length),
        throwsFormatException);
  });

  test('point of control chooses the lower actual band on an exact tie', () {
    final snapshot = _admit([
      _trade(0, 999, 10001, '999', true),
      _trade(1, 1001, 10001, '0.003', true),
      _trade(2, 1500, 10004, '0.003', false),
      _trade(3, 2000, 10020, '999', false),
    ]);
    final event = BinanceTradeFootprint.fromSnapshot(snapshot,
            intervalMs: 1000, ticksPerLevel: 1)
        .tape
        .events
        .single;
    expect(snapshot.formatPrice(event.pointOfControl!.priceFloor), '100.01');
    expect(
        qty(event.pointOfControl!.buy + event.pointOfControl!.sell), '0.003');
  });

  test(
      'independent bucket-first price aggregation across 900 prints, 18 settings and all witness cutoffs',
      () {
    final rng = Random(771);
    final raw = <Map<String, Object>>[];
    final times = <int>[], cents = <int>[], micros = <int>[], seller = <bool>[];
    var ms = 17;
    for (var i = 0; i < 900; i++) {
      ms += rng.nextInt(30);
      times.add(ms);
      cents.add(10001 + rng.nextInt(160));
      micros.add(1 + rng.nextInt(400000));
      seller.add(rng.nextBool());
      raw.add(_trade(i, ms, cents.last,
          '0.${micros.last.toString().padLeft(6, '0')}', seller.last));
    }
    final source = _admit(raw);
    String microLabel(int n) => (n / 1000000)
        .toStringAsFixed(6)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
    for (final interval in [250, 500, 1000, 2000, 5000, 10000]) {
      for (final width in [1, 7, 20]) {
        final expected = <int, Map<int, (int, int)>>{};
        final lowBoundary = (times.first ~/ interval + 1) * interval;
        final highBoundary = times.last ~/ interval * interval;
        for (var i = 0; i < times.length; i++) {
          if (times[i] < lowBoundary || times[i] >= highBoundary) continue;
          final time = _base + times[i] ~/ interval * interval;
          final row = (cents[i] ~/ width) * width;
          final levels = expected.putIfAbsent(time, () => {});
          final (buy, sell) = levels[row] ?? (0, 0);
          levels[row] =
              seller[i] ? (buy, sell + micros[i]) : (buy + micros[i], sell);
        }
        final projection = BinanceTradeFootprint.fromSnapshot(source,
            intervalMs: interval, ticksPerLevel: width);
        expect({
          for (final e in projection.tape.events)
            e.startUtcMs: {
              for (final level in e.levels)
                level.priceFloor ~/ 1000000: (qty(level.buy), qty(level.sell)),
            }
        }, {
          for (final entry in expected.entries)
            entry.key: {
              for (final level in entry.value.entries)
                level.key: (
                  microLabel(level.value.$1),
                  microLabel(level.value.$2)
                ),
            }
        });
        for (final cut in [0, 1, 40, 65, 182, 347, 612, 900]) {
          final trimmed = BinanceTradeFootprint.fromSnapshot(source,
              intervalMs: interval,
              ticksPerLevel: width,
              revealedSourceCount: cut);
          expect(
              trimmed.tape.events
                  .map((e) => (e.startUtcMs, e.endUtcMs, e.buy, e.sell)),
              projection.tape.events
                  .where((e) => e.boundaryWitnessOrdinal < cut)
                  .map((e) => (e.startUtcMs, e.endUtcMs, e.buy, e.sell)));
        }
      }
    }
  });

  var registeredTimelineFonts = false;
  Future<void> registerTimelineFonts() async {
      if (!registeredTimelineFonts) {
        final sdk = Platform.environment['FLUTTER_ROOT'];
        final paths = {
          'FootprintTimelineLatin':
              '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
          'FootprintTimelineArabic':
              '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
          'sans-serif': '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
          'MaterialIcons':
              '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        };
        for (final entry in paths.entries) {
          final bytes = File(entry.value).readAsBytesSync();
          await (FontLoader(entry.key)
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
        registeredTimelineFonts = true;
      }
  }

  for (final code in ['en', 'ar']) {
    testWidgets('$code interval tape preserves ties and excludes the closing witness',
        (t) async {
      await t.binding.setSurfaceSize(const Size(390, 840));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final directory = Platform.environment['TRADELAB_TAPE_RENDER'];
      if (directory != null) await registerTimelineFonts();
      final snapshot = _admit([
        _trade(0, 0, 10001, '99', false),
        _trade(1, 1000, 10001, '2', false),
        _trade(2, 1100, 10041, '3', true),
        _trade(3, 2000, 10001, '4', false),
        _trade(4, 2000, 10041, '5', true),
        _trade(5, 3000, 10001, '999', false),
      ]);
      const root = Key('interval-tape-capture');
      await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: directory == null ? null : ThemeData(
            fontFamily: 'FootprintTimelineLatin',
            fontFamilyFallback: const ['FootprintTimelineArabic'],
            brightness: code == 'ar' ? Brightness.dark : Brightness.light,
          ),
          home: Preview34BinanceFootprint(snapshot: snapshot),
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        final target = key(id);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap('footprint-interval-prints');
      const prefix = 'preview34-footprint-band-';
      final first = key('${prefix}trade-1003');
      final second = key('${prefix}trade-1004');
      expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(second).dy));
      expect(key('${prefix}trade-1002'), findsNothing);
      expect(key('${prefix}trade-1005'), findsNothing);
      if (directory != null) {
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(directory).create(recursive: true);
            await File('$directory/tape-$code.png').writeAsBytes(
                png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await tap('${prefix}side-buy');
      expect(first, findsOneWidget);
      expect(second, findsNothing);
      await tap('${prefix}side-sell');
      expect(first, findsNothing);
      expect(second, findsOneWidget);
      await tap('${prefix}back');
      await tap('preview34-binance-footprint-interval-0');
      await tap('footprint-interval-prints');
      expect(key('${prefix}trade-1001'), findsOneWidget);
      expect(key('${prefix}trade-1002'), findsOneWidget);
      expect(first, findsNothing);
      expect(t.takeException(), isNull);
    });
  }
  for (final code in ['en', 'ar']) {
    testWidgets(
        '$code Footprint goes to newest time without replacing an older witness',
        (t) async {
      final source = Platform.environment['TRADELAB_RANGE_PUBLIC'];
      final actual = source == null
          ? null
          : jsonDecode(File('$source/trades.json').readAsStringSync()) as List;
      final snapshot = actual == null
          ? _admit([
              for (var i = 0; i < 10; i++)
                _trade(
                    i, 200 + 1000 * i, 10000 + 20 * i, '${i + 1}.5', i.isEven),
            ])
          : BinanceTradeRange.admit(
              symbol: 'BTCUSDT',
              exchangeInfo:
                  jsonDecode(File('$source/exchange.json').readAsStringSync()),
              individualTrades: actual,
              cutoffUtcMs: actual.last['time'] as int);
      t.view.physicalSize = const Size(320, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final captureDir = actual == null
          ? Platform.environment['TRADELAB_FOOTPRINT_CUMULATIVE_EVIDENCE']
          : Platform.environment['TRADELAB_FOOTPRINT_TIMELINE_EVIDENCE'];
      if (captureDir != null) await registerTimelineFonts();
      const root = Key('footprint-timeline-evidence');
      await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: captureDir == null
              ? null
              : ThemeData(
                  fontFamily: 'FootprintTimelineLatin',
                  fontFamilyFallback: const ['FootprintTimelineArabic'],
                ),
          home: Preview34BinanceFootprint(snapshot: snapshot),
        ),
      ));
      Future<void> capture(String state) async {
        if (captureDir == null) return;
        final originalSize = t.view.physicalSize;
        if (actual == null) {
          t.view.physicalSize = Size(originalSize.width, 1050);
          await t.pumpAndSettle();
          final readout =
              find.byKey(const Key('preview34-binance-footprint-cumulative'));
          await t.ensureVisible(readout);
          await t.pumpAndSettle();
          expect(t.getRect(find.byKey(root)).contains(t.getCenter(readout)),
              isTrue);
        }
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
        Directory(captureDir).createSync(recursive: true);
        final label = actual == null ? 'Cumulative-Synthetic' : 'Timeline';
        File('$captureDir/TradeLab-Footprint-$label-$code-$state-Linux.png')
            .writeAsBytesSync(bytes!);
        if (actual == null) {
          t.view.physicalSize = originalSize;
          await t.pumpAndSettle();
        }
      }

      await t.pumpAndSettle();
      Finder key(String suffix) =>
          find.byKey(Key('preview34-binance-footprint-$suffix'));
      for (final duration in [250, 500, 1000]) {
        final label = find.descendant(
            of: key('duration-$duration'), matching: find.byType(RichText));
        expect(t.renderObject<RenderParagraph>(label.first).didExceedMaxLines,
            isFalse,
            reason: 'Duration must remain readable at 320 dp ($code)');
      }
      final timeline = key('timeline');
      final view = t.widget<ListView>(timeline);
      final scroll = view.controller!;
      final last =
          key('interval-${view.childrenDelegate.estimatedChildCount! - 1}');
      final latest = key('latest');
      expect(last.hitTestable(), findsOneWidget);
      expect(t.widget<PreviewAction>(latest).onPressed, isNull);
      if (actual == null) {
        final text = t.widget<Text>(key('cumulative')).data!;
        expect(text, contains('-4'));
        expect(text, contains('#1001'));
        expect(text, contains(code == 'ar' ? 'التراكمي' : 'Contiguous'));
        if (captureDir != null) await capture('newest-selection');
      }
      await t.drag(timeline, const Offset(550, 0));
      await t.pumpAndSettle();
      expect(scroll.offset, greaterThan(300));
      final old = key('interval-0');
      expect(old.hitTestable(), findsOneWidget);
      await t.tap(old);
      await t.pumpAndSettle();
      final witness = t.widget<Text>(key('witness')).data;
      final total = t.widget<Text>(key('total')).data;
      final cumulative = t.widget<Text>(key('cumulative')).data;
      if (actual == null) expect(cumulative, contains('2.5'));
      expect(t.widget<PreviewAction>(old).selected, isTrue);
      expect(t.widget<PreviewAction>(latest).onPressed, isNotNull);
      await capture('older');
      await t.tap(latest);
      await t.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(last.hitTestable(), findsOneWidget);
      expect(t.widget<PreviewAction>(last).selected, isFalse);
      expect(t.widget<Text>(key('witness')).data, witness);
      expect(t.widget<Text>(key('total')).data, total);
      expect(t.widget<Text>(key('cumulative')).data, cumulative);
      expect(t.widget<PreviewAction>(latest).onPressed, isNull);
      await capture('latest');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Footprint names restart after a gap in witnessed intervals',
      (t) async {
    final snapshot = _admit([
      _trade(0, 999, 10001, '999', false),
      _trade(1, 1000, 10001, '3.2', false),
      _trade(2, 3000, 10001, '0.2', true),
      _trade(3, 4000, 10001, '0.7', false),
      _trade(4, 5000, 10001, '888', false),
    ]);
    await t.pumpWidget(
        MaterialApp(home: Preview34BinanceFootprint(snapshot: snapshot)));
    await t.pumpAndSettle();
    final cumulative =
        find.byKey(const Key('preview34-binance-footprint-cumulative'));
    final reset =
        find.byKey(const Key('preview34-binance-footprint-cumulative-reset'));
    expect(t.widget<Text>(cumulative).data,
        'Contiguous cumulative Δ: 0.5 · intervals: 2 · from #1002');
    expect(t.widget<Text>(reset).data,
        'Restarted after a gap in witnessed intervals.');
    final first =
        find.byKey(const Key('preview34-binance-footprint-interval-0'));
    await t.tap(first);
    await t.pumpAndSettle();
    expect(t.widget<Text>(cumulative).data,
        'Contiguous cumulative Δ: 3.2 · intervals: 1 · from #1001');
    expect(reset, findsNothing);
  });

  testWidgets('duration remaps the same contributing trade, not a bucket start',
      (t) async {
    final snapshot = _admit(_fixture);
    await t.pumpWidget(MaterialApp(
      home: Preview34BinanceFootprint(snapshot: snapshot),
    ));
    await t.pumpAndSettle();
    Finder footprint(String name) =>
        find.byKey(Key('preview34-binance-footprint-$name'));
    Future<void> tap(String id) async {
      final target = footprint(id);
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    String witness() => t.widget<Text>(footprint('witness')).data!;
    await tap('duration-250');
    final narrow = BinanceTradeFootprint.fromSnapshot(snapshot,
        intervalMs: 250, ticksPerLevel: 20);
    final target =
        narrow.tape.events.indexWhere((bar) => bar.startUtcMs == _base + 1750);
    expect(target, greaterThanOrEqualTo(0));
    await tap('interval-$target');
    expect(witness(), contains('#1004–1005'));
    await tap('previous');
    expect(witness(), contains('#1002–1003'));
    await tap('previous');
    expect(witness(), contains('#1001–1001'));
    expect(t.widget<PreviewAction>(footprint('previous')).onPressed, isNull);
    await tap('next');
    expect(witness(), contains('#1002–1003'));
    await tap('next');
    expect(witness(), contains('#1004–1005'));

    await tap('duration-1000');
    expect(witness(), contains('#1002–1005'));
    expect(witness(), isNot(contains('#1006–1007')));

    await tap('duration-10000');
    expect(footprint('witness'), findsNothing);
    expect(footprint('anchor-unavailable'), findsOneWidget);
    await tap('duration-250');
    expect(witness(), contains('#1004–1005'));
  });

  testWidgets('locate an unmounted exact POC row and inspect only its prints',
      (t) async {
    t.view.physicalSize = const Size(320, 690);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final snapshot = _admit([
      _trade(0, 999, 10203, '1000', false),
      for (var i = 0; i < 40; i++)
        _trade(i + 1, 1000 + 20 * i, 10003 + 20 * i,
            i == 10 ? '29.75000001' : '0.25', i.isEven),
      _trade(41, 2000, 10203, '1000', false),
    ]);
    await t.pumpWidget(MaterialApp(
      home: Preview34BinanceFootprint(snapshot: snapshot),
    ));
    await t.pumpAndSettle();
    Finder footprint(String name) =>
        find.byKey(Key('preview34-binance-footprint-$name'));
    final ladder = footprint('levels');
    final row = footprint('band-10200000000');
    final jump = footprint('focus-poc');
    expect(
        t.widget<Text>(footprint('poc')).data, 'POC: 102–102.19 · 29.75000001');
    expect(row, findsNothing, reason: 'POC is beyond lazy paint/cache range');
    final list = t.widget<ListView>(ladder);
    final before = t.widget<Text>(footprint('witness')).data;
    await t.ensureVisible(jump);
    await t.tap(jump);
    await t.pumpAndSettle();
    expect(list.controller!.offset, greaterThan(1000));
    expect(row.hitTestable(), findsOneWidget);
    expect(t.getCenter(row).dy, closeTo(t.getCenter(ladder).dy, 1));
    expect(t.widget<Text>(footprint('witness')).data, before);
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-footprint-band-trade-1011')),
        findsOneWidget);
    expect(find.byKey(const Key('preview34-footprint-band-trade-1000')),
        findsNothing);
    expect(find.byKey(const Key('preview34-footprint-band-trade-1041')),
        findsNothing);
    expect(find.text('Base quantity: 29.75000001'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'qualified real route shows side ladders and witnesses; empty interval settings never guess',
      (t) async {
    const root = Key('footprint-evidence');
    final evidence = Platform.environment['TRADELAB_FOOTPRINT_EVIDENCE'];
    final pocEvidence = Platform.environment['TRADELAB_FOOTPRINT_POC_EVIDENCE'];
    final intervalEvidence =
        Platform.environment['TRADELAB_FOOTPRINT_INTERVAL_EVIDENCE'];
    final usesEvidenceFont =
        evidence != null || pocEvidence != null || intervalEvidence != null;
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
      snapshot = _admit(_fixture);
    }
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (usesEvidenceFont) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['FootprintEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
      final sdk = Platform.environment['FLUTTER_ROOT'];
      final icons = Platform.environment['EVIDENCE_ICONS'] ??
          (sdk == null
              ? null
              : '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (icons != null) {
        final bytes = File(icons).readAsBytesSync();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final bars = [
      for (var i = 0; i < 7; i++)
        PineChartCandle(TradeCandle(100, 102, 99, 101), _base + i * 60000,
            _base + (i + 1) * 60000)
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: usesEvidenceFont ? 'FootprintEvidence' : null),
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
    final tile = find.byKey(const Key('preview34-type-volumeFootprint'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(ordinary, findsNothing);
    expect(
        t.element(find.byKey(const Key('preview34-canvas-area'),
            skipOffstage: false)),
        same(original));
    expect(ModalRoute.of(t.element(inline)), same(rawRoute));
    final ladder = find.byKey(const Key('preview34-binance-footprint-levels'));
    final total = find.byKey(const Key('preview34-binance-footprint-total'));
    final cumulative =
        find.byKey(const Key('preview34-binance-footprint-cumulative'));
    final witness =
        find.byKey(const Key('preview34-binance-footprint-witness'));
    expect(ladder, findsOneWidget);
    final events = BinanceTradeFootprint.fromSnapshot(snapshot,
            intervalMs: 1000, ticksPerLevel: 20)
        .tape
        .events;
    final latest = events.last;
    if (public == null) {
      expect(t.widget<Text>(cumulative).data,
          'Contiguous cumulative Δ: 99999999999999998.5734560099999999999999 · intervals: 2 · from #1002');
    }
    expect(t.widget<Text>(total).data,
        'Sell ${qty(latest.sell)} · Buy ${qty(latest.buy)} · Δ ${qty(latest.delta)}');
    expect(
        t.widget<Text>(witness).data,
        contains(
            'right witness #${snapshot.trades[latest.boundaryWitnessOrdinal].id}'));
    Future<void> captureInterval(String name) async {
      if (intervalEvidence == null) return;
      expect(t.takeException(), isNull);
      // Record the whole evidence card without changing the functional
      // route's compact viewport or active interval before and after capture.
      final originalSize = t.view.physicalSize;
      t.view.physicalSize = Size(originalSize.width, 1080);
      await t.pumpAndSettle();
      await t.ensureVisible(witness);
      await t.pumpAndSettle();
      final witnessRect = t.getRect(witness);
      final surfaceRect = t.getRect(find.byKey(root));
      expect(witnessRect.isEmpty, isFalse);
      expect(surfaceRect.contains(witnessRect.center), isTrue);
      final scroll = Scrollable.maybeOf(t.element(witness));
      if (scroll != null) {
        expect(
            t
                .getRect(find.byWidget(scroll.widget))
                .contains(witnessRect.center),
            isTrue);
      }
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File('$intervalEvidence/footprint-$name-en.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
      t.view.physicalSize = originalSize;
      await t.pumpAndSettle();
    }

    if (intervalEvidence != null)
      expect(events.length, greaterThanOrEqualTo(2));
    await captureInterval('latest');
    if (events.length >= 2) {
      final previous = find.byKey(
          Key('preview34-binance-footprint-interval-${events.length - 2}'));
      await t.ensureVisible(previous);
      await t.tap(previous);
      await t.pumpAndSettle();
      expect(
          t.widget<Text>(witness).data,
          contains(
              'right witness #${snapshot.trades[events[events.length - 2].boundaryWitnessOrdinal].id}'));
      if (public == null) {
        expect(t.widget<Text>(cumulative).data,
            'Contiguous cumulative Δ: 99999999999999999.2234560099999999999999 · intervals: 1 · from #1002');
      }
      await captureInterval('previous');
      final latestButton = find.byKey(
          Key('preview34-binance-footprint-interval-${events.length - 1}'));
      await t.ensureVisible(latestButton);
      await t.tap(latestButton);
      await t.pumpAndSettle();
    }

    if (intervalEvidence != null) {
      File('$intervalEvidence/evidence.json').writeAsStringSync(jsonEncode({
        'renderer': 'Flutter widget on Linux',
        'trades': public == null
            ? 'synthetic_test_fixture'
            : 'offline_public_snapshot',
        'android_verified': false,
        'device_or_reference_parity': false,
        'route': 'actual_inline_volume_footprint',
        'symbol': 'BTCUSDT',
        'interval_ms': 1000,
        'right_witness_ids': {
          'latest': snapshot.trades[latest.boundaryWitnessOrdinal].id,
          'previous': snapshot
              .trades[events[events.length - 2].boundaryWitnessOrdinal].id,
        },
      }));
    }

    final unchangedWitness = t.widget<Text>(witness).data;
    final ranked = [...latest.levels]..sort((a, b) {
        final byVolume = (b.buy + b.sell).compareTo(a.buy + a.sell);
        return byVolume == 0 ? a.priceFloor.compareTo(b.priceFloor) : byVolume;
      });
    final point = find.byKey(const Key('preview34-binance-footprint-poc'));
    final bandLow = snapshot.formatPrice(ranked.first.priceFloor);
    final bandHigh = snapshot.formatPrice(ranked.first.priceCeiling);
    final bandLabel = bandLow == bandHigh ? bandLow : '$bandLow–$bandHigh';
    expect(t.widget<Text>(point).data,
        'POC: $bandLabel · ${qty(ranked.first.buy + ranked.first.sell)}');
    if (public == null) {
      expect(find.byKey(const Key('preview34-binance-footprint-poc-row')),
          findsOneWidget);
    }
    final originalPoint = t.widget<Text>(point).data;
    final firstBand = latest.levels.first;
    final metric = find.byKey(
        Key('preview34-binance-footprint-value-${firstBand.priceFloor}'));
    Future<void> chooseMode(String mode) async {
      final button = find.byKey(Key('preview34-binance-footprint-cells-$mode'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
    }

    final modeRects = [
      for (final mode in ['sides', 'total', 'delta'])
        t.getRect(find.byKey(Key('preview34-binance-footprint-cells-$mode'))),
    ];
    expect(modeRects.map((r) => r.top).toSet(), hasLength(1));
    for (final rect in modeRects) {
      expect(rect.height, greaterThanOrEqualTo(44));
      expect(rect.width, greaterThanOrEqualTo(44));
    }

    await chooseMode('total');
    expect(
        find.descendant(
            of: metric,
            matching: find.text(qty(firstBand.buy + firstBand.sell))),
        findsOneWidget);
    await chooseMode('delta');
    expect(
        find.descendant(
            of: metric,
            matching: find.text(qty(firstBand.buy - firstBand.sell))),
        findsOneWidget);
    expect(t.widget<Text>(witness).data, unchangedWitness);
    expect(t.widget<Text>(point).data, originalPoint);
    final input = find.byKey(const Key('preview34-binance-footprint-band'));
    final apply = find.byKey(const Key('preview34-binance-footprint-apply'));
    Future<void> applyBand(String band) async {
      await t.ensureVisible(input);
      await t.pumpAndSettle();
      await t.enterText(input, band);
      await t.ensureVisible(apply);
      await t.pumpAndSettle();
      expect(apply.hitTestable(), findsOneWidget);
      await t.tap(apply);
      await t.pumpAndSettle();
    }

    final occupied = find
        .byKey(Key('preview34-binance-footprint-band-${firstBand.priceFloor}'));
    await t.ensureVisible(occupied);
    await t.tap(occupied);
    await t.pumpAndSettle();
    final bandRoute = find.byKey(const Key('preview34-footprint-band-route'));
    expect(bandRoute, findsOneWidget);
    expect(ModalRoute.of(t.element(bandRoute)), same(rawRoute));
    final prints = snapshot.trades
        .getRange(latest.firstTradeOrdinal, latest.lastTradeOrdinal + 1)
        .where((trade) =>
            trade.priceUnits >= firstBand.priceFloor &&
            trade.priceUnits <= firstBand.priceCeiling)
        .toList();
    expect(
        t
            .widget<Text>(
                find.byKey(const Key('preview34-footprint-band-count')))
            .data,
        startsWith('${prints.length} actual trades'));
    final firstPrint = prints.first;
    final printRow =
        find.byKey(Key('preview34-footprint-band-trade-${firstPrint.id}'));
    expect(
        find.descendant(
            of: printRow,
            matching: find.text('Base quantity: ${firstPrint.quantity}')),
        findsOneWidget);
    expect(
        find.descendant(
            of: printRow,
            matching: find.text(
                firstPrint.buyerMaker ? 'Aggressor sell' : 'Aggressor buy')),
        findsOneWidget);
    expect(
        find.byKey(Key(
            'preview34-footprint-band-trade-${snapshot.trades[latest.boundaryWitnessOrdinal].id}')),
        findsNothing);
    final bandEvidence =
        Platform.environment['TRADELAB_FOOTPRINT_BAND_EVIDENCE'];
    if (bandEvidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File(bandEvidence).writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
    }
    for (final (side, expectedSide, amount) in [
      ('buy', false, firstBand.buy),
      ('sell', true, firstBand.sell),
    ]) {
      await t.tap(find.byKey(Key('preview34-footprint-band-side-$side')));
      await t.pumpAndSettle();
      final selectedPrints =
          prints.where((trade) => trade.buyerMaker == expectedSide).toList();
      final count = find.byKey(const Key('preview34-footprint-band-count'));
      expect(t.widget<Text>(count).data,
          startsWith('${selectedPrints.length} actual trades'));
      expect(
          t
              .widget<Text>(
                  find.byKey(const Key('preview34-footprint-band-side-volume')))
              .data,
          startsWith('Base volume: ${qty(amount)}'));
      final notional =
          find.byKey(const Key('preview34-footprint-band-side-notional'));
      if (selectedPrints.isNotEmpty && snapshot.assets?.quote != null) {
        final sum = selectedPrints.fold(
            BigInt.zero,
            (acc, trade) =>
                acc +
                BigInt.from(trade.priceUnits) *
                    BinanceSpotBaseQuantity.fromAdmittedDecimal(
                        trade.quantity));
        expect(t.widget<Text>(notional).data,
            'Observed traded notional: ${BinanceSpotQuoteNotional.label(sum)} ${snapshot.assets!.quote}');
      } else {
        expect(notional, findsNothing);
      }
      if (selectedPrints.isEmpty) {
        expect(find.byKey(const Key('preview34-footprint-band-side-empty')),
            findsOneWidget);
      } else {
        expect(
            find.byKey(Key(
                'preview34-footprint-band-trade-${selectedPrints.first.id}')),
            findsOneWidget);
      }
      for (final opposite
          in prints.where((trade) => trade.buyerMaker != expectedSide)) {
        expect(find.byKey(Key('preview34-footprint-band-trade-${opposite.id}')),
            findsNothing);
      }
    }
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.widget<Text>(witness).data, unchangedWitness);
    final pointJump =
        find.byKey(const Key('preview34-binance-footprint-focus-poc'));
    await t.ensureVisible(pointJump);
    await t.tap(pointJump);
    await t.pumpAndSettle();
    expect(
        find
            .byKey(const Key('preview34-binance-footprint-poc-row'))
            .hitTestable(),
        findsOneWidget);
    expect(t.widget<Text>(witness).data, unchangedWitness);
    if (pocEvidence != null && public != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File(pocEvidence).writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
    }
    if (evidence != null) {
      await applyBand('100');
      final route = find
          .ancestor(of: input, matching: find.byType(SingleChildScrollView))
          .first;
      final scroll =
          find.descendant(of: route, matching: find.byType(Scrollable)).first;
      t.state<ScrollableState>(scroll).position.jumpTo(0);
      await t.pumpAndSettle();
      expect(t.widget<Text>(total).data, contains(qty(latest.buy)));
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
      File(evidence).writeAsBytesSync(bytes!);
    }

    if (public != null) {
      await applyBand('100');
      final toggle =
          find.byKey(const Key('preview34-binance-footprint-toggle-imbalance'));
      final ratio =
          find.byKey(const Key('preview34-binance-footprint-ratio-500'));
      await t.ensureVisible(toggle);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      final source = BinanceTradeFootprint.fromSnapshot(snapshot,
              intervalMs: 1000, ticksPerLevel: 100)
          .tape
          .events
          .last;
      int level(String expected) => source.levels
          .singleWhere(
              (row) => snapshot.formatPrice(row.priceFloor) == expected)
          .priceFloor;
      // Independently calculated on the immutable 1000-print public receipt:
      // sell .53826 vs upper buy .03339; buy .01643 vs lower sell .00003.
      expect(find.byKey(Key('footprint-sell-imbalance-${level('45242')}')),
          findsOneWidget);
      expect(find.byKey(Key('footprint-buy-imbalance-${level('45241')}')),
          findsOneWidget);
      await t.ensureVisible(ratio);
      await t.pumpAndSettle();
      await t.tap(ratio);
      await t.pumpAndSettle();
      expect(t.widget<Text>(witness).data, unchangedWitness);
      expect(find.byKey(Key('footprint-buy-imbalance-${level('45241')}')),
          findsOneWidget);
      await t.ensureVisible(toggle);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(find.byKey(Key('footprint-buy-imbalance-${level('45241')}')),
          findsNothing);
    }

    final auctionToggle =
        find.byKey(const Key('preview34-binance-footprint-toggle-auctions'));
    final high =
        find.byKey(const Key('preview34-binance-footprint-auction-high'));
    final low =
        find.byKey(const Key('preview34-binance-footprint-auction-low'));
    await t.ensureVisible(auctionToggle);
    await t.tap(auctionToggle);
    await t.pumpAndSettle();
    final auction = latest.auctionEdges!;
    expect(
        t.widget<Text>(high).data,
        startsWith(
            'Aggressor sell at high ${snapshot.formatPrice(auction.high)}: ${qty(auction.sellAtHigh)}'));
    expect(
        t.widget<Text>(low).data,
        startsWith(
            'Aggressor buy at low ${snapshot.formatPrice(auction.low)}: ${qty(auction.buyAtLow)}'));
    expect(t.widget<Text>(witness).data, unchangedWitness);
    await t.tap(auctionToggle);
    await t.pumpAndSettle();
    expect(high, findsNothing);

    await applyBand('0');
    expect(find.byKey(const Key('preview34-binance-footprint-invalid')),
        findsOneWidget);
    expect(t.widget<Text>(total).data, contains(qty(latest.buy)));
    await applyBand('٤٠');
    expect(find.byKey(const Key('preview34-binance-footprint-invalid')),
        findsNothing);
    expect(t.widget<Text>(total).data, contains(qty(latest.buy)));
    final noInterval =
        find.byKey(const Key('preview34-binance-footprint-duration-10000'));
    await t.ensureVisible(noInterval);
    await t.pumpAndSettle();
    expect(noInterval.hitTestable(), findsOneWidget);
    await t.tap(noInterval);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-binance-footprint-empty')),
        findsOneWidget);
    expect(ladder, findsNothing);
    await t.tap(find.byKey(const Key('preview34-binance-footprint-exit')));
    await t.pumpAndSettle();
    expect(t.element(ordinary), same(original));
    expect(t.takeException(), isNull);
  });
}
