import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_range.dart';
import 'package:tradelab_flutter/data/fixed_tick_renko.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_binance_range.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_witness_navigation.dart';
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
  test('Range and Renko ruler emits witnessed UTC times without duplicate labels', () {
    final epoch = DateTime.utc(2026, 1, 1, 23, 59, 59).millisecondsSinceEpoch;
    List<(int, String)> ticks(List<int> offsets, {int first = 0, int? end}) =>
      preview34ObservedTradeAxisTicks(
        barCount: offsets.length, first: first, end: end ?? offsets.length,
        step: 110,
        timeAt: (i) {
          expect(i >= first && i < (end ?? offsets.length), isTrue);
          return epoch + offsets[i];
        },
      ).toList();

    expect(ticks([0, 0, 0, 0]), [(0, '23:59:59')]);
    expect(ticks([0, 0, 250, 250, 600]), [
      (0, '23:59:59.000'), (2, '23:59:59.250'), (4, '23:59:59.600'),
    ]);
    expect(ticks([0, 500, 1000, 1000]), [
      (0, '01-01 23:59:59'), (2, '01-02 00:00:00'),
    ]);
    expect(ticks([0, 200, 200, 1000], first: 1, end: 3), [
      (1, '23:59:59'),
    ]);
    expect(ticks([0], end: 0), isEmpty);
  });

  testWidgets('Range Bar lists its exact prints, Renko offers no path',
      (t) async {
    final snapshot = _snapshot([
      _trade(0, 10000), _trade(1, 10200), _trade(2, 10270), _trade(3, 10400),
    ]);
    await t.pumpWidget(MaterialApp(
      home: Preview34BinanceTradeChart(
        snapshot: snapshot, kind: Preview34BinanceTradeKind.range),
    ));
    await t.pumpAndSettle();
    final toggle = find.byKey(const Key('preview34-binance-range-source-toggle'));
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    final count = find.byKey(const Key('preview34-binance-range-source-count'));
    expect(t.widget<Text>(count).data,
        '3 original trades · includes opening and closing prints');
    for (final id in [1001, 1002, 1003]) {
      expect(find.byKey(Key('preview34-binance-range-source-trade-$id')),
          findsOneWidget);
    }
    expect(find.byKey(const Key('preview34-binance-range-source-trade-1000')),
        findsNothing);
    await t.pumpWidget(MaterialApp(
      home: Preview34BinanceTradeChart(
        snapshot: snapshot, kind: Preview34BinanceTradeKind.renko),
    ));
    await t.pumpAndSettle();
    expect(toggle, findsNothing);
    expect(find.byKey(const Key('preview34-binance-renko-source-list')),
        findsNothing);
  });

  test('trade preference scope includes exact exchange symbol and tick size', () {
    final raw = [_trade(0, 10000), _trade(1, 11000)];
    final btc = _snapshot(raw);
    BinanceTradeRange market(String symbol, String tick) =>
        BinanceTradeRange.admit(
          symbol: symbol,
          exchangeInfo: {
            'symbols': [
              {
                'symbol': symbol,
                'status': 'TRADING',
                'isSpotTradingAllowed': true,
                'filters': [
                  {'filterType': 'PRICE_FILTER', 'tickSize': tick},
                ],
              }
            ],
          },
          individualTrades: raw,
          cutoffUtcMs: _time + 5000,
        );
    final eth = market('ETHUSDT', '0.01000000');
    final repriced = market('BTCUSDT', '0.10000000');
    final prefs = Preview34TradeChartPresets();
    prefs.commit(Preview34BinanceTradeKind.renko, btc, 37);
    expect(prefs.read(Preview34BinanceTradeKind.renko, btc), 37);
    expect(prefs.read(Preview34BinanceTradeKind.renko, eth), isNull);
    expect(prefs.read(Preview34BinanceTradeKind.renko, repriced), isNull);
    expect(prefs.read(Preview34BinanceTradeKind.range, btc), isNull);
    final selected = btc.trades.last;
    final pin = (
      id: selected.id, utcMs: selected.utcMs, priceUnits: selected.priceUnits,
      displayClose: selected.priceUnits
    );
    prefs.commitPin(Preview34BinanceTradeKind.renko, btc, '15m', pin);
    expect(prefs.readPin(Preview34BinanceTradeKind.renko, btc, '15m'), pin);
    expect(prefs.readPin(Preview34BinanceTradeKind.renko, btc, '5m'), isNull);
    expect(prefs.readPin(Preview34BinanceTradeKind.range, btc, '15m'), isNull);
    expect(prefs.readPin(Preview34BinanceTradeKind.renko, eth, '15m'), isNull);
    expect(prefs.readPin(Preview34BinanceTradeKind.renko, repriced, '15m'), isNull);

  });


  testWidgets(
    'inline trade presets are applied-only and capacity checked on each new snapshot',
    (t) async {
      t.view.physicalSize = const Size(390, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final first = _snapshot([_trade(0, 10003), _trade(1, 10653)]);
      final overflow = _snapshot([_trade(20, 10003), _trade(21, 15003)]);
      final newest = _snapshot([_trade(22, 12003), _trade(23, 12803)]);
      var snapshot = first;
      final chart = [
        for (var i = 0; i < 8; i++)
          PineChartCandle(
            TradeCandle(100, 102, 99, 101),
            _time + i * 300000,
            _time + (i + 1) * 300000,
          ),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onImmersive: (_) {},
              onAccount: () {},
              loadRange: (_) async => snapshot,
              loadMarket: (symbol, interval) async => PreviewFixture(
                'Controlled data',
                'BINANCE:${symbol.code}',
                interval,
                chart,
                const [],
                null,
              ),
              loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Controlled data',
                'BINANCE:${symbol.code}',
                interval,
                const [],
                const [],
                null,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Finder key(String id) => find.byKey(Key('preview34-$id'));
      Finder field(String mode, String id) => key('binance-$mode-$id');
      String ticks(String mode) =>
          t.widget<TextField>(field(mode, 'ticks')).controller!.text;
      String? trade(String mode) => t.widget<Text>(field(mode, 'trade')).data;
      Future<void> open(String mode) async {
        for (final id in ['chart-more', 'chart-type-row', 'type-$mode']) {
          await t.ensureVisible(key(id));
          await t.tap(key(id));
          await t.pumpAndSettle();
        }
        expect(field(mode, 'mode'), findsOneWidget);
      }

      Future<void> change(
        String mode,
        String value, {
        bool apply = true,
      }) async {
        await t.enterText(field(mode, 'ticks'), value);
        if (apply) await t.tap(field(mode, 'apply'));
        await t.pumpAndSettle();
      }

      Future<void> exit(String mode) async {
        await t.tap(field(mode, 'exit'));
        await t.pumpAndSettle();
        expect(key('canvas-area'), findsOneWidget);
      }

      await open('renko');
      await change('renko', '١');
      expect(ticks('renko'), '1');
      expect(trade('renko'), 'Market trade #1001: 106.53');
      await change('renko', '0');
      expect(field('renko', 'invalid'), findsOneWidget);
      await change('renko', '765', apply: false);
      await exit('renko');

      await open('range');
      expect(ticks('range'), '100');
      await change('range', '37');
      await exit('range');

      snapshot = overflow;
      await open('renko');
      expect(ticks('renko'), '100');
      expect(field('renko', 'saved-size-unavailable'), findsOneWidget);
      expect(trade('renko'), 'Market trade #1021: 150.03');
      await exit('renko');

      snapshot = newest;
      await open('renko');
      expect(ticks('renko'), '1');
      expect(field('renko', 'saved-size-unavailable'), findsNothing);
      expect(trade('renko'), 'Market trade #1023: 128.03');
      await exit('renko');

      await open('range');
      expect(ticks('range'), '37');
      expect(trade('range'), 'Market trade #1023: 128.03');
      await exit('range');
      snapshot = _snapshot([
        _trade(20, 10003),
        _trade(21, 10853),
        _trade(22, 10024),
        _trade(23, 12055),
      ]);

      Future<void> witness(String mode, String action) async {
        final button = field(mode, 'witness-$action');
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
      }

      await open('range');
      expect(trade('range'), 'Market trade #1023: 120.55');
      await witness('range', 'previous');
      expect(trade('range'), 'Market trade #1022: 100.24');
      await change('range', '1000');
      expect(field('range', 'inspection-unavailable'), findsOneWidget);
      expect(trade('range'), 'Market trade #1022: 100.24');
      expect(field('range', 'close'), findsNothing);
      await change('range', '100');
      expect(field('range', 'close'), findsOneWidget);
      await witness('range', 'next');
      expect(trade('range'), 'Market trade #1023: 120.55');
      await exit('range');

      await open('renko');
      await change('renko', '100');
      expect(trade('renko'), 'Market trade #1023: 120.55');
      final time = t.widget<Text>(field('renko', 'time')).data;
      await witness('renko', 'previous');
      expect(trade('renko'), 'Market trade #1022: 100.24');
      expect(t.widget<Text>(field('renko', 'time')).data, time,
          reason: 'ID, not timestamp alone, distinguishes equal-ms trades');
      expect(t.widget<Text>(field('renko', 'close')).data,
          'Synthetic brick close: 101.03');
      await witness('renko', 'next');
      expect(trade('renko'), 'Market trade #1023: 120.55');
      expect(t.widget<Text>(field('renko', 'close')).data,
          'Synthetic brick close: 120.03');

      await witness('renko', 'previous');
      await change('renko', '1000');
      expect(field('renko', 'inspection-unavailable'), findsOneWidget);
      expect(trade('renko'), 'Market trade #1022: 100.24');
      expect(t.widget<Text>(field('renko', 'time')).data, time);
      expect(field('renko', 'close'), findsNothing);
      expect(field('renko', 'brick'), findsNothing);
      final receipt = field('renko', 'toggle-receipt');
      await t.ensureVisible(receipt);
      await t.tap(receipt);
      await t.pumpAndSettle();
      expect(field('renko', 'receipt-quantity'), findsOneWidget);
      expect(field('renko', 'receipt-side'), findsOneWidget);
      expect(field('renko', 'receipt-brick-count'), findsNothing);
      await witness('renko', 'latest');
      expect(trade('renko'), 'Market trade #1023: 120.55');
      expect(field('renko', 'inspection-unavailable'), findsNothing);
      final recordedSourceTime = t.widget<Text>(field('renko', 'time')).data;
      await exit('renko');
      snapshot = _snapshot([
        _trade(21, 10853), _trade(22, 10024), _trade(23, 12055), _trade(24, 15055),
      ]);
      await open('renko');
      expect(ticks('renko'), '1000');
      expect(trade('renko'), 'Market trade #1023: 120.55');
      expect(t.widget<Text>(field('renko', 'time')).data, recordedSourceTime);
      await exit('renko');

      snapshot = _snapshot([
        _trade(22, 10024), _trade(23, 12056), _trade(24, 15055),
      ]);
      await open('renko');
      expect(field('renko', 'trade'), findsNothing);
      expect(find.text('The selected trade is not in this verified trade window.'),
          findsOneWidget);
      await witness('renko', 'latest');
      expect(trade('renko'), 'Market trade #1024: 150.55',
          reason: 'user explicitly selects newest witnessed market trade');
      await t.ensureVisible(field('renko', 'toggle-lookup'));
      await t.tap(field('renko', 'toggle-lookup'));
      await t.pumpAndSettle();
      Future<void> search(String id) async {
        final input = field('renko', 'lookup-id');
        final find = field('renko', 'lookup-submit');
        await t.ensureVisible(input);
        await t.enterText(input, id);
        await t.tap(find);
        await t.pumpAndSettle();
      }

      await search('١٠٢٢');
      expect(trade('renko'), 'Market trade #1022: 100.24');
      expect(field('renko', 'close'), findsNothing);
      expect(field('renko', 'receipt-quantity'), findsOneWidget);
      expect(field('renko', 'receipt-brick-count'), findsNothing);
      await search('1021');
      expect(field('renko', 'lookup-miss'), findsOneWidget);
      expect(trade('renko'), 'Market trade #1022: 100.24');
      await search('1024');
      expect(field('renko', 'lookup-miss'), findsNothing);
      expect(trade('renko'), 'Market trade #1024: 150.55');
      expect(field('renko', 'close'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );


  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets('${locale.languageCode}: trade lens retires at chart scope changes',
        (t) async {
      t.view.physicalSize = const Size(390, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final renderDir = Platform.environment['TRADELAB_INLINE_TRADE_EVIDENCE'];
      if (renderDir != null) {
        for (final font in ['NotoSans', 'NotoSansArabic']) {
          final raw = File('/usr/share/fonts/truetype/noto/$font-Regular.ttf')
              .readAsBytesSync();
          await (FontLoader(font)..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }
      const capture = Key('inline-trade-capture');
      final active = ValueNotifier(true);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(active.dispose);
      addTearDown(symbols.dispose);
      final snapshot = _snapshot([
        _trade(0, 10003),
        _trade(1, 10653),
        _trade(2, 10404),
        _trade(3, 10753),
      ]);
      final requests = <Completer<BinanceTradeRange>>[];
      final requested = <String>[];
      final calls = <(String, String)>[];
      PreviewFixture fixture(TradeSymbol symbol, String interval) =>
          PreviewFixture(
            'Synthetic closed candles',
            'BINANCE:${symbol.code}',
            interval,
            [
              for (var i = 0; i < 7; i++)
                PineChartCandle(TradeCandle(100, 102, 99, 101, sourceVolume: 1),
                  _time + i * (interval == '15m' ? 900000 : 300000),
                  _time + (i + 1) * (interval == '15m' ? 900000 : 300000))
            ],
            const [],
            null,
          );
      await t.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        theme: renderDir == null ? null : ThemeData(
          fontFamily: 'NotoSans', fontFamilyFallback: const ['NotoSansArabic']),

        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: ValueListenableBuilder<bool>(
          valueListenable: active,
          builder: (context, visible, _) => Preview34ChartScreen(
            active: visible,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () => fail('Read-only lenses do not open accounts'),
            loadRange: (symbol) {
              requested.add(symbol.code);
              final pending = Completer<BinanceTradeRange>();
              requests.add(pending);
              return pending.future;
            },
            loadMarket: (symbol, interval) async {
              calls.add((symbol.code, interval));
              return fixture(symbol, interval);
            },
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
              'Synthetic empty older window', 'BINANCE:${symbol.code}',
              interval, const [], const [], null),
          ),
        )),
      )));
      await t.pumpAndSettle();
      Finder key(String k) => find.byKey(Key(k));
      final inline = key('preview34-inline-binance-trades');
      final pending = key('preview34-trade-snapshot-pending');
      final canvas = key('preview34-canvas-area');
      Future<void> start({String mode = 'range'}) async {
        await t.tap(key('preview34-chart-more'));
        await t.pumpAndSettle();
        final type = key('preview34-chart-type-row');
        await t.ensureVisible(type);
        await t.tap(type);
        await t.pumpAndSettle();
        final tile = key('preview34-type-$mode');
        await t.ensureVisible(tile);
        await t.tap(tile);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(pending, findsOneWidget);
      }

      await start();
      active.value = false;
      await t.pumpAndSettle();
      expect(pending, findsNothing);
      active.value = true;
      await t.pumpAndSettle();
      await start(mode: 'renko');
      requests[0].complete(snapshot);
      await t.pump();
      expect(pending, findsOneWidget);
      expect(inline, findsNothing);
      requests[1].complete(snapshot);
      await t.pumpAndSettle();
      expect(inline, findsOneWidget);
      if (renderDir != null) {
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$renderDir/inline-renko-${locale.languageCode}.png')
                .writeAsBytesSync(png!.buffer.asUint8List(
                  png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      active.value = false;
      await t.pumpAndSettle();
      expect(inline, findsNothing);
      expect(canvas, findsOneWidget);
      active.value = true;
      await t.pumpAndSettle();

      await start();
      await t.tap(key('preview34-interval'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final frame = key('preview34-interval-option-15m');
      await t.ensureVisible(frame);
      await t.tap(frame);
      await t.pumpAndSettle();
      expect(calls.last, ('BTCUSDT', '15m'));
      requests[2].complete(snapshot);
      await t.pumpAndSettle();
      expect(inline, findsNothing);

      await start();
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      await t.pumpAndSettle();
      expect(calls.last, ('ETHUSDT', '15m'));
      requests[3].complete(snapshot);
      await t.pumpAndSettle();
      expect(inline, findsNothing);
      await start(mode: 'volumeFootprint');
      requests[4].complete(snapshot);
      await t.pumpAndSettle();
      expect(inline, findsNothing);
      expect(canvas, findsOneWidget);
      expect(find.text(locale.languageCode == 'ar' ? 'وصل رمز مختلف.'
        : 'The trade source returned a different symbol.'), findsOneWidget);
      await start();
      await t.tap(key('preview34-replay'));
      await t.pumpAndSettle();
      expect(key('preview34-replay-price-only'), findsOneWidget);
      expect(pending, findsNothing);
      requests[5].complete(snapshot);
      await t.pumpAndSettle();
      expect(inline, findsNothing);
      expect(key('preview34-replay-price-only'), findsOneWidget);
      expect(requested, [
        'BTCUSDT', 'BTCUSDT', 'BTCUSDT', 'BTCUSDT', 'ETHUSDT', 'ETHUSDT',
      ]);
      expect(t.takeException(), isNull);
    });
  }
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
    final rawRoute = ModalRoute.of(element);
    final inline = find.byKey(const Key('preview34-inline-binance-trades'));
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
    expect(t.element(find.byKey(
      const Key('preview34-canvas-area'), skipOffstage: false)), same(element));
    expect(ModalRoute.of(t.element(inline)), same(rawRoute));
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
    await t.binding.handlePopRoute();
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
    await t.binding.handlePopRoute();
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
    final rawRoute = ModalRoute.of(element);
    final inline = find.byKey(const Key('preview34-inline-binance-trades'));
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
    expect(t.element(find.byKey(
      const Key('preview34-canvas-area'), skipOffstage: false)), same(element));
    expect(ModalRoute.of(t.element(inline)), same(rawRoute));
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
      expect(t.widget<Text>(unavailable).data,
          'The selected trade has no displayed brick at this size.');
      expect(t.widget<Text>(trace).data, traceBefore);
      expect(t.widget<Text>(time).data, timeBefore);
      expect(close, findsNothing,
          reason: 'no synthetic brick is emitted for the retained market trade');
    }
    await change('100');
    expect(t.widget<Text>(trace).data, traceBefore);
    expect(t.widget<Text>(close).data, closeBefore);
    expect(t.widget<Text>(time).data, timeBefore);
    Finder receipt(String field) =>
        find.byKey(Key('preview34-binance-renko-receipt-$field'));
    final toggle = find.byKey(const Key('preview34-binance-renko-toggle-receipt'));
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    final shownId = int.parse(RegExp(r'#(\d+)')
        .firstMatch(t.widget<Text>(trace).data!)!.group(1)!);
    final witnessed = snapshot.trades.singleWhere((trade) => trade.id == shownId);
    final unit = snapshot.assets?.base;
    expect(t.widget<Text>(receipt('quantity')).data,
        'Base quantity: ${witnessed.quantity}${unit == null ? '' : ' $unit'}');
    expect(t.widget<Text>(receipt('side')).data,
        witnessed.buyerMaker ? 'Aggressor sell' : 'Aggressor buy');
    if (public != null) {
      expect(t.widget<Text>(receipt('notional')).data, endsWith(' USDT'));
    }
    if (public == null) {
      final next = receipt('brick-1');
      final previous = receipt('brick--1');
      expect(t.widget<Text>(receipt('brick-count')).data,
          'Brick 1 of 6 retained for this trade');
      await t.ensureVisible(next);
      await t.tap(next);
      await t.pumpAndSettle();
      expect(t.widget<Text>(receipt('brick-count')).data,
          'Brick 2 of 6 retained for this trade');
      expect(t.widget<Text>(close).data, 'Synthetic brick close: 102.03');
      expect(t.widget<Text>(trace).data, traceBefore);
      expect(t.widget<Text>(time).data, timeBefore);
      await t.ensureVisible(previous);
      await t.tap(previous);
      await t.pumpAndSettle();
      expect(t.widget<Text>(close).data, closeBefore);
    }
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(receipt('quantity'), findsNothing);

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
      final committedTicks = <int>[];
      var pinCommits = 0;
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
          home: Preview34BinanceTradeChart(
            snapshot: admitted,
            kind: kind,
            onTicksCommitted: committedTicks.add,
            onPinCommitted: (_) => pinCommits++,
          ),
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
      Preview34EventWitnessNavigation navigation() =>
          t.widget<Preview34EventWitnessNavigation>(
            find.byType(Preview34EventWitnessNavigation),
          );
      final retiredNavigation = navigation().previous ?? navigation().next;
      expect(retiredNavigation, isNotNull);
      // Reprojection may run while the two fingers remain down. It retires
      // the prior visual scope rather than transferring its ongoing gesture.
      Future<void> applyProjection(int ticks, {required bool viaKeyboard}) async {
        final field = key('ticks');
        final apply = key('apply');
        await t.ensureVisible(field);
        await t.enterText(field, '$ticks');
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, '$ticks');
        final previous = view().projection;
        final previousCommits = committedTicks.toList();
        if (viaKeyboard) {
          await t.testTextInput.receiveAction(TextInputAction.done);
        } else {
          await t.ensureVisible(apply);
          await t.pumpAndSettle();
          expect(apply.hitTestable(), findsOneWidget);
          await t.tap(apply);
        }
        await t.pumpAndSettle();
        expect(committedTicks, [...previousCommits, ticks]);
        expect(view().projection, isNot(same(previous)));
      }

      // Submit through the real keyboard action while the plot's two
      // pointers are active. Avoid adding a third competing tap recognizer.
      await applyProjection(200, viaKeyboard: true);
      final afterApply = zoom();
      await a.moveTo(origin + const Offset(131, 90));
      await b.moveTo(origin + const Offset(159, 90));
      await t.pumpAndSettle();
      await a.up();
      await b.up();
      await t.pumpAndSettle();
      expect(zoom(), afterApply);
      await applyProjection(100, viaKeyboard: false);
      expect(committedTicks, [200, 100]);
      expect(t.widget<Text>(key('trade')).data, raw);
      expect(t.widget<Text>(key('time')).data, utc);
      expect(t.widget<Text>(key('close')).data, price);
      final beforeStale = pinCommits;
      retiredNavigation!();
      await t.pumpAndSettle();
      expect(pinCommits, beforeStale);
      expect(t.widget<Text>(key('trade')).data, raw);
      expect(t.widget<Text>(key('time')).data, utc);
      final freshNavigation = navigation().previous ?? navigation().next;
      expect(freshNavigation, isNotNull);
      freshNavigation!();
      await t.pumpAndSettle();
      expect(pinCommits, beforeStale + 1);
      final navigated = t.widget<Text>(key('trade')).data;
      expect(navigated, isNot(raw));
      await t.ensureVisible(plot);
      await t.pumpAndSettle();
      expect(plot.hitTestable(), findsOneWidget);
      final beforeDrag = scroll.offset;
      await t.drag(plot, const Offset(-110, 0));
      await t.pumpAndSettle();
      expect(scroll.offset, lessThan(beforeDrag));
      expect(t.widget<Text>(key('trade')).data, navigated);
      expect(t.takeException(), isNull);
    });
  }
}
