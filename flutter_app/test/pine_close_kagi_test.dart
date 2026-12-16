import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_kagi_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_kagi_preferences.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_kagi.dart';

PineChartCandle bar(int n, double close, {bool confirmed = true}) =>
    PineChartCandle(TradeCandle(close, close + 1, close - 1, close),
        1700000100000 + n * 60000, 1700000100000 + (n + 1) * 60000,
        confirmed: confirmed);

void main() {
  test('Kagi presets isolate exact market and interval keys and bound storage',
      () {
    final presets = Preview34KagiPresets();
    const key = (symbol: 'BINANCE:BTCUSDT', interval: '15m');
    const value = (
      causalAtr: true,
      causalPercentage: false,
      absolute: 500.0,
      atrLength: 6,
      percentBps: 100
    );
    presets.commit(key, value);
    expect(presets.forScope(key), value);
    presets.commitZoom(key, 3);
    presets.commitZoom(key, 4);
    expect(presets.zoomFor(key), 3);
    expect(presets.zoomFor((symbol: key.symbol, interval: '5m')),
        Preview34KagiPresets.defaultZoom);
    expect(presets.zoomFor((symbol: 'BINANCE:ETHUSDT', interval: key.interval)),
        Preview34KagiPresets.defaultZoom);
    expect(presets.forScope((symbol: 'BINANCE:BTCUSDT', interval: '5m')),
        preview34DefaultKagiPreset);
    expect(presets.forScope((symbol: 'BINANCE:ETHUSDT', interval: '15m')),
        preview34DefaultKagiPreset);
    for (var i = 0; i < Preview34KagiPresets.capacity; i++) {
      presets.commit((symbol: 'BINANCE:TEST$i', interval: '15m'), value);
      presets.commitZoom((symbol: 'BINANCE:TEST$i', interval: '15m'), 2);
    }
    expect(presets.forScope(key), preview34DefaultKagiPreset);
    expect(presets.zoomFor(key), Preview34KagiPresets.defaultZoom);
  });

  testWidgets(
      'reopening a revised Kagi close requires an explicit latest selection',
      (t) async {
    final source = [for (var i = 0; i < 6; i++) bar(i, 100 + 2.0 * i)];
    final saved = PineCloseKagi.rawWitness(source[3]);
    final altered = [
      ...source.take(3),
      PineChartCandle(const TradeCandle(106, 108, 105, 106),
          source[3].openUtcMs, source[3].closeUtcMs),
      ...source.skip(4),
    ];
    final stored = <KagiRawWitness>[];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: Preview34KagiPanel(
          symbol: 'BINANCE:BTCUSDT',
          interval: '1m',
          height: 220,
          source: altered,
          witness: saved,
          onWitnessCommitted: stored.add),
    ))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-kagi-inspection-unavailable')),
        findsOneWidget);
    expect(find.byKey(const Key('preview34-kagi-market')), findsNothing);
    expect(stored, isEmpty);
    final latest =
        find.byKey(const Key('preview34-kagi-select-latest-witness'));
    await t.ensureVisible(latest);
    await t.tap(latest);
    await t.pumpAndSettle();
    expect(find.text('Original market close: 110.0'), findsOneWidget);
    expect(stored.single, PineCloseKagi.rawWitness(source.last));
  });

  test('causal percentage uses previous raw close, no suffix or gap inference',
      () {
    final source = [
      bar(0, 100),
      bar(1, 100.99),
      bar(2, 101.5),
      bar(3, 102.01),
      bar(4, 101.0),
      bar(5, 100.99),
      bar(8, 500),
      bar(9, 503),
      bar(10, 506),
      bar(11, 900, confirmed: false),
    ];
    final all = PineCloseKagi.fromCausalPercentage(source, source.length,
        basisPoints: 100);
    // Row 5 uses the skipped 101.0 close, not the leg endpoint 102.01:
    // it exactly clears a threshold of 1.01 by moving 1.02.
    expect(all.tape.events.map((event) => (event.sourceOrdinal, event.tip)),
        [(2, 101.5), (3, 102.01), (5, 100.99), (8, 506.0)]);
    for (var n = 0; n <= source.length; n++) {
      final prefix =
          PineCloseKagi.fromCausalPercentage(source, n, basisPoints: 100);
      expect(prefix.tape.events,
          all.tape.events.where((event) => event.sourceOrdinal < n));
    }
    expect(
        () => PineCloseKagi.fromCausalPercentage(source, source.length,
            basisPoints: 0),
        throwsFormatException);
  });

  test('fixed reversal oracle: seed, extensions, exact threshold and gaps', () {
    final rows = [
      for (final (i, close)
          in [100, 101, 103, 105, 103, 102, 99, 99, 102, 104].indexed)
        bar(i, close.toDouble()),
      bar(12, 150),
      bar(13, 151),
      bar(14, 147),
      bar(15, 152),
      bar(17, 25),
      bar(18, 28),
      bar(19, 900, confirmed: false),
    ];
    final full = PineCloseKagi.fromRevealed(rows, rows.length, reversal: 3);
    final marks = full.tape.events
        .map((e) => (e.sourceOrdinal, e.origin, e.tip, e.leg, e.segment));
    expect(marks, [
      (2, 100.0, 103.0, 0, 0),
      (3, 100.0, 105.0, 0, 0),
      (5, 105.0, 102.0, 1, 0),
      (6, 105.0, 99.0, 1, 0),
      (8, 99.0, 102.0, 2, 0),
      (9, 99.0, 104.0, 2, 0),
      (12, 150.0, 147.0, 3, 1),
      (13, 147.0, 152.0, 4, 1),
      (15, 25.0, 28.0, 5, 2),
    ]);
    expect(full.gaps, 2);
    for (var end = 0; end <= rows.length; end++) {
      final partial = PineCloseKagi.fromRevealed(rows, end, reversal: 3);
      expect(partial.tape.events,
          full.tape.events.where((e) => e.sourceOrdinal < end));
    }
    final address = full.tape.addressAt(6, revealedSourceCount: rows.length)!;
    expect(full.tape.resolve(address, revealedSourceCount: 12), isNull);
    expect(full.tape.resolve(address, revealedSourceCount: 13)?.market,
        same(rows[12]));
  });

  test('causal Wilder ATR uses earlier raw range and restarts after a gap', () {
    PineChartCandle raw(int n, double high, double low, double close) {
      final row = bar(n, close);
      return PineChartCandle(
          TradeCandle(close, high, low, close, sourceVolume: 1),
          row.openUtcMs,
          row.closeUtcMs);
    }

    final rows = [
      raw(0, 101, 99, 100),
      raw(1, 101, 99, 100),
      raw(2, 190, 98, 103),
      raw(3, 104, 97, 98),
      raw(4, 100, 69, 70),
      raw(8, 201, 199, 200),
      raw(9, 201, 199, 200),
      raw(10, 203, 199, 202),
    ];
    final result = PineCloseKagi.fromCausalAtr(rows, rows.length, length: 2);
    expect(result.tape.events.map((x) => (x.sourceOrdinal, x.tip, x.segment)),
        [(2, 103.0, 0), (4, 70.0, 0), (7, 202.0, 1)]);
    expect(result.gaps, 1);
    for (var end = 0; end <= rows.length; end++) {
      expect(PineCloseKagi.fromCausalAtr(rows, end, length: 2).tape.events,
          result.tape.events.where((event) => event.sourceOrdinal < end));
    }
    final other = [...rows]..[2] = raw(2, 104, 102, 103);
    final changed = PineCloseKagi.fromCausalAtr(other, other.length, length: 2);
    expect(changed.tape.events.first, result.tape.events.first);
    expect(changed.tape.events[1].sourceOrdinal, 3);
    expect(() => PineCloseKagi.fromCausalAtr(rows, rows.length, length: 1),
        throwsFormatException);
  });

  test('independent extrema oracle over 1400 close samples and 4 thresholds',
      () {
    final rng = Random(904);
    final closes = <int>[300];
    for (var i = 1; i < 1400; i++) {
      closes.add(closes.last + rng.nextInt(15) - 7);
    }
    final rows = [
      for (final (i, value) in closes.indexed) bar(i, value.toDouble())
    ];
    for (final amount in [1, 3, 9, 24]) {
      // Batch oracle: find first threshold breach; then search for the next
      // close that reverses the running extrema. Collect record highs/lows
      // strictly inside those segments, not per-row updates of the projector.
      final expected = <(int, double, double, int)>[];
      var first = closes.indexWhere((v) => (v - closes.first).abs() >= amount);
      var origin = closes.first;
      var leg = 0;
      while (first >= 0) {
        final up = closes[first] > origin;
        var reversal = -1;
        var extreme = origin;
        for (var i = first; i < closes.length; i++) {
          final close = closes[i];
          if (up ? close > extreme : close < extreme) {
            extreme = close;
            expected.add((i, origin.toDouble(), extreme.toDouble(), leg));
          } else if ((extreme - close).abs() >= amount) {
            reversal = i;
            break;
          }
        }
        origin = extreme;
        first = reversal;
        leg++;
      }
      final actual = PineCloseKagi.fromRevealed(rows, rows.length,
              reversal: amount.toDouble())
          .tape
          .events;
      expect(actual.map((e) => (e.sourceOrdinal, e.origin, e.tip, e.leg)),
          expected);
    }
  });

  test('fractional threshold is exact; rejects rounded and overlapping inputs',
      () {
    final rows = [bar(0, .21), bar(1, .31), bar(2, .22), bar(3, .21)];
    expect(
        PineCloseKagi.fromRevealed(rows, 4, reversal: .1)
            .tape
            .events
            .map((e) => e.sourceOrdinal),
        [1, 3]);
    expect(() => PineCloseKagi.fromRevealed(rows, 4, reversal: .000000001),
        throwsFormatException);
    expect(
        () => PineCloseKagi.fromRevealed([rows.first, rows.first], 2,
            reversal: .1),
        throwsFormatException);
  });

  final public5 = Platform.environment['TRADELAB_COMPARE_PUBLIC_RECEIPT'];
  final public15 = Platform.environment['TRADELAB_COMPARE_PUBLIC_15M_RECEIPT'];
  testWidgets(
      'checksummed public Binance 15m Kagi readout keeps original close and UTC',
      (tester) async {
    final evidence = Platform.environment['TRADELAB_KAGI_PUBLIC_EVIDENCE'];
    final arEvidence =
        Platform.environment['TRADELAB_KAGI_PUBLIC_ARABIC_EVIDENCE'];
    final locale = ValueNotifier(const Locale('en'));
    addTearDown(locale.dispose);
    if (evidence != null || arEvidence != null) {
      final raw = ByteData.sublistView(
          File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
              .readAsBytesSync());
      for (final family in ['KagiArchiveEvidence', 'sans-serif']) {
        await (FontLoader(family)..addFont(Future.value(raw))).load();
      }
    }
    if (arEvidence != null) {
      final glyphs = ByteData.sublistView(
          File('/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf')
              .readAsBytesSync());
      await (FontLoader('KagiArchiveArabic')..addFont(Future.value(glyphs)))
          .load();
    }
    List<PineChartCandle> readArchive(String file, String frame) {
      final receipt = jsonDecode(File(file).readAsStringSync()) as Map;
      expect(receipt['provider'], 'Binance Spot');
      expect(receipt['interval'], frame);
      final rows = (receipt['series'] as Map)['BTCUSDT'] as List;
      expect(rows, hasLength(80));
      return [
        for (final row in rows.cast<List>())
          PineChartCandle(
            TradeCandle(
                double.parse(row[2] as String),
                double.parse(row[3] as String),
                double.parse(row[4] as String),
                double.parse(row[5] as String),
                sourceVolume: double.parse(row[6] as String)),
            row[0] as int,
            row[1] as int,
          ),
      ];
    }

    final five = readArchive(public5!, '5m');
    final fifteen = readArchive(public15!, '15m');
    final seenFrames = <String>[];
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const frameKey = ValueKey('public-kagi-evidence');
    await tester.pumpWidget(RepaintBoundary(
      key: frameKey,
      child: ValueListenableBuilder<Locale>(
        valueListenable: locale,
        builder: (_, language, child) => MaterialApp(
          locale: language,
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          debugShowCheckedModeBanner: false,
          theme: evidence == null && arEvidence == null
              ? null
              : ThemeData(
                  fontFamily: language.languageCode == 'ar'
                      ? 'KagiArchiveArabic'
                      : 'KagiArchiveEvidence',
                  fontFamilyFallback: const [
                    'KagiArchiveEvidence',
                    'KagiArchiveArabic'
                  ],
                ),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadMarket: (symbol, interval) async {
              expect(symbol.code, 'BTCUSDT');
              expect(interval, isIn(['5m', '15m']));
              seenFrames.add(interval);
              return PreviewFixture(
                  'Binance Spot archive',
                  'BINANCE:BTCUSDT',
                  interval == '5m' ? '5' : '15',
                  interval == '5m' ? five : fifteen,
                  const [],
                  null);
            },
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Archive boundary',
                'BINANCE:${symbol.code}',
                interval == '5m' ? '5' : '15',
                const [],
                const [],
                null),
          )),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    Finder byKey(String k) => find.byKey(Key(k));
    Future<void> tap(String k) async {
      await tester.ensureVisible(byKey(k));
      await tester.tap(byKey(k));
      await tester.pumpAndSettle();
    }

    Future<void> capture(String path) async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(frameKey));
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final bytes =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File(path).writeAsBytesSync(bytes.buffer
              .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        } finally {
          image.dispose();
        }
      });
    }

    await tap('preview34-interval');
    await tap('preview34-interval-option-15m');
    expect(seenFrames, ['5m', '15m']);
    await tap('preview34-chart-more');
    await tap('preview34-chart-type-row');
    await tap('preview34-type-kagi');
    await tester.enterText(byKey('preview34-kagi-reversal'), '500');
    await tap('preview34-kagi-apply');
    expect(tester.widget<Text>(byKey('preview34-kagi-leg-count')).data,
        'Reversal 500.0 · 11 legs');
    final plot = byKey('preview34-kagi-plot');
    await tester.tapAt(tester.getTopRight(plot) + const Offset(-12, 90));
    await tester.pumpAndSettle();
    String read(String k) => tester.widget<Text>(byKey(k)).data!;
    expect(read('preview34-kagi-inspection-position'), 'Point 2 of 2');
    expect(read('preview34-kagi-market'), 'Original market close: 84738.33');
    expect(read('preview34-kagi-source-time'), '2025-12-01T19:30:00.000Z');
    await tap('preview34-kagi-inspect--1');
    expect(read('preview34-kagi-inspection-position'), 'Point 1 of 2');
    expect(read('preview34-kagi-market'), 'Original market close: 84791.92');
    expect(read('preview34-kagi-source-time'), '2025-12-01T18:45:00.000Z');
    if (evidence != null) {
      await capture(
          evidence.replaceFirst(RegExp(r'\.png$'), '-Traditional.png'));
    }
    await tap('preview34-kagi-atr');
    expect(read('preview34-kagi-leg-count'), 'ATR 14 · 11 legs');
    final scroll = byKey('preview34-kagi-event-scroll');
    await tester.tapAt(tester.getTopRight(scroll) + const Offset(-12, 75));
    await tester.pumpAndSettle();
    final inspectedUtc = DateTime.parse(read('preview34-kagi-source-time'))
        .millisecondsSinceEpoch;
    final sameRawClose =
        fifteen.singleWhere((bar) => bar.closeUtcMs == inspectedUtc);
    expect(read('preview34-kagi-market'),
        'Original market close: ${sameRawClose.candle.close}');
    expect(seenFrames, ['5m', '15m']);
    await tester.enterText(byKey('preview34-kagi-reversal'), '6');
    await tap('preview34-kagi-apply');
    expect(read('preview34-kagi-applied-setting'), 'Applied ATR length: 6');
    await tap('preview34-kagi-traditional');
    expect(read('preview34-kagi-applied-setting'), 'Applied reversal: 500.0');
    await tap('preview34-kagi-atr');
    expect(read('preview34-kagi-applied-setting'), 'Applied ATR length: 6');
    await tester.tapAt(tester.getTopRight(scroll) + const Offset(-12, 75));
    await tester.pumpAndSettle();
    final persistedUtc = read('preview34-kagi-source-time');
    final persistedClose = read('preview34-kagi-market');
    await tester.enterText(byKey('preview34-kagi-reversal'), '99');
    await tap('preview34-kagi-exit');
    Future<void> openKagi() async {
      await tap('preview34-chart-more');
      await tap('preview34-chart-type-row');
      await tap('preview34-type-kagi');
    }

    await openKagi();
    expect(read('preview34-kagi-applied-setting'), 'Applied ATR length: 6');
    expect(
        tester
            .widget<TextField>(byKey('preview34-kagi-reversal'))
            .controller!
            .text,
        '6');
    expect(read('preview34-kagi-source-time'), persistedUtc);
    expect(read('preview34-kagi-market'), persistedClose);
    await tap('preview34-kagi-exit');
    await tap('preview34-interval');
    await tap('preview34-interval-option-5m');
    await openKagi();
    expect(read('preview34-kagi-applied-setting'), 'Applied reversal: 1.0');
    await tap('preview34-kagi-exit');
    await tap('preview34-interval');
    await tap('preview34-interval-option-15m');
    await openKagi();
    expect(read('preview34-kagi-applied-setting'), 'Applied ATR length: 6');
    expect(read('preview34-kagi-source-time'), persistedUtc);
    expect(read('preview34-kagi-market'), persistedClose);
    expect(seenFrames, ['5m', '15m', '5m', '15m']);
    final methods = ['preview34-kagi-traditional', 'preview34-kagi-atr'];
    for (final name in methods) {
      expect(tester.getSize(byKey(name)).height, greaterThanOrEqualTo(48));
    }
    expect(tester.getTopLeft(byKey(methods[0])).dy,
        tester.getTopLeft(byKey(methods[1])).dy);
    if (evidence != null) await capture(evidence);
    if (arEvidence != null) {
      locale.value = const Locale('ar');
      await tester.pumpAndSettle();
      expect(read('preview34-kagi-applied-setting'), 'فترة ATR المعتمدة: 6');
      expect(read('preview34-kagi-synthetic-leg'),
          matches(r'^الضلع المحسوب: من \u2066-?[0-9.]+\u2069 إلى \u2066-?[0-9.]+\u2069$'));
      expect(read('preview34-kagi-market'), startsWith('إغلاق السوق الأصلي:'));
      expect(tester.getTopLeft(byKey(methods[0])).dy,
          tester.getTopLeft(byKey(methods[1])).dy);
      await capture(arEvidence);
    }
    if (arEvidence != null) {
      locale.value = const Locale('en');
      await tester.pumpAndSettle();
    }
    await tap('preview34-kagi-percentage');
    expect(
        read('preview34-kagi-applied-setting'), 'Applied causal reversal: 1%');
    expect(find.textContaining('Not TradingView LTP.'), findsOneWidget);
    await tester.enterText(byKey('preview34-kagi-reversal'), '٠٫٥');
    await tap('preview34-kagi-apply');
    expect(read('preview34-kagi-applied-setting'),
        'Applied causal reversal: 0.5%');
    await tester.enterText(byKey('preview34-kagi-reversal'), '0.551');
    await tap('preview34-kagi-apply');
    expect(byKey('preview34-kagi-invalid'), findsOneWidget);
    expect(read('preview34-kagi-applied-setting'),
        'Applied causal reversal: 0.5%');
    await tap('preview34-kagi-exit');
    await openKagi();
    expect(read('preview34-kagi-applied-setting'),
        'Applied causal reversal: 0.5%');
    await tap('preview34-kagi-atr');
    expect(read('preview34-kagi-applied-setting'), 'Applied ATR length: 6');
    await tap('preview34-kagi-percentage');
    expect(read('preview34-kagi-applied-setting'),
        'Applied causal reversal: 0.5%');
    expect(tester.takeException(), isNull);
  }, skip: public5 == null || public15 == null);

  testWidgets(
      'chart type opens Kagi, real settings change paths, source crosshair and exit',
      (t) async {
    const root = Key('kagi-evidence');
    final evidence = Platform.environment['TRADELAB_KAGI_EVIDENCE'];
    t.view.physicalSize = const Size(360, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final family in ['KagiEvidence', 'sans-serif']) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final source = [
      for (final (i, p) in [
        100,
        101,
        105,
        110,
        108,
        101,
        99,
        106,
        111,
        108,
        101,
        105,
        114,
        104,
        100
      ].indexed)
        bar(i + (i >= 9 ? 3 : 0), p.toDouble()),
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme:
              ThemeData(fontFamily: evidence == null ? null : 'KagiEvidence'),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadMarket: (symbol, interval) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                source,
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
    final regular = find.byKey(const Key('preview34-canvas-area'));
    final element = t.element(regular);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-kagi'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(regular, findsNothing);
    final plot = find.byKey(const Key('preview34-kagi-plot'));
    expect(plot, findsOneWidget);
    final summary = find.byKey(const Key('preview34-kagi-leg-count'));
    final before = t.widget<Text>(summary).data;
    final input = find.byKey(const Key('preview34-kagi-reversal'));
    final apply = find.byKey(const Key('preview34-kagi-apply'));
    await t.enterText(input, '0');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, before);
    expect(find.byKey(const Key('preview34-kagi-invalid')), findsOneWidget);
    await t.enterText(input, '٤٫٠');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, isNot(before));
    expect(t.widget<Text>(summary).data, contains('Reversal 4.0'));
    expect(t.widget<TextField>(input).controller!.text, '4.0',
        reason:
            'The applied value remains readable after accepting localized input.');
    final market = find.byKey(const Key('preview34-kagi-market'));
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 80));
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, contains('110.0'));
    final older = find.byKey(const Key('preview34-kagi-inspect--1'));
    final newer = find.byKey(const Key('preview34-kagi-inspect-1'));
    final position =
        find.byKey(const Key('preview34-kagi-inspection-position'));
    final sourceTime = find.byKey(const Key('preview34-kagi-source-time'));
    final tipUtc = t.widget<Text>(sourceTime).data;
    final positionBefore = t.widget<Text>(position).data;
    await t.ensureVisible(older);
    await t.tap(older);
    await t.pumpAndSettle();
    expect(positionBefore, 'Point 2 of 2');
    expect(t.widget<Text>(position).data, 'Point 1 of 2');
    expect(t.widget<Text>(market).data, 'Original market close: 105.0');
    final inspectedUtc = t.widget<Text>(sourceTime).data;
    expect(inspectedUtc, isNot(tipUtc));
    expect(
        inspectedUtc,
        DateTime.fromMillisecondsSinceEpoch(source[2].closeUtcMs, isUtc: true)
            .toIso8601String());
    await t.tap(newer);
    await t.pumpAndSettle();
    expect(t.widget<Text>(sourceTime).data, tipUtc);
    await t.tap(older);
    await t.pumpAndSettle();
    Future<void> applyReversal(String amount) async {
      await t.ensureVisible(input);
      await t.enterText(input, amount);
      await t.tap(apply);
      await t.pumpAndSettle();
    }

    await applyReversal('7');
    expect(plot, findsOneWidget);
    expect(market, findsNothing);
    expect(find.byKey(const Key('preview34-kagi-inspection-unavailable')),
        findsOneWidget);
    await applyReversal('4');
    expect(t.widget<Text>(market).data, 'Original market close: 105.0');
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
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
    final atr = find.byKey(const Key('preview34-kagi-atr'));
    await t.ensureVisible(atr);
    await t.tap(atr);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-kagi-atr-scope')), findsOneWidget);
    await applyReversal('٢');
    expect(t.widget<Text>(summary).data, contains('ATR 2'));
    expect(t.widget<Text>(market).data, 'Original market close: 105.0');
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
    await applyReversal('1');
    expect(find.byKey(const Key('preview34-kagi-invalid')), findsOneWidget);
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
    final traditional = find.byKey(const Key('preview34-kagi-traditional'));
    await t.ensureVisible(traditional);
    await t.tap(traditional);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, contains('Reversal 4.0'));
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
    final axis = find.byType(Preview34EventAxisPinch);
    final plus = find.byKey(const Key('preview34-kagi-zoom-1'));
    await t.ensureVisible(plus);
    await t.tap(plus);
    await t.pumpAndSettle();
    expect(t.widget<Preview34EventAxisPinch>(axis).zoom, 2);
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);

    Future<void> exit() async {
      await t.tap(find.byKey(const Key('preview34-kagi-exit')));
      await t.pumpAndSettle();
    }

    Future<void> reopen() async {
      await t.tap(find.byKey(const Key('preview34-chart-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(type);
      await t.tap(type);
      await t.pumpAndSettle();
      await t.ensureVisible(tile);
      await t.tap(tile);
      await t.pumpAndSettle();
    }

    await exit();
    expect(t.element(regular), same(element));
    expect(plot, findsNothing);
    await reopen();
    expect(t.widget<Preview34EventAxisPinch>(axis).zoom, 2);
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
    expect(t.widget<Text>(summary).data, contains('Reversal 4.0'));
    await exit();
    symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
    await t.pumpAndSettle();
    await reopen();
    expect(t.widget<Preview34EventAxisPinch>(axis).zoom,
        Preview34KagiPresets.defaultZoom);
    expect(t.takeException(), isNull);
  });
  testWidgets('leg navigation lands on exact adjacent witnesses across a gap',
      (t) async {
    final source = [
      bar(0, 100), bar(1, 105), bar(2, 107),
      bar(5, 200), bar(6, 207), bar(7, 211),
    ];
    final pins = <KagiRawWitness>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Preview34KagiPanel(
            symbol: 'BINANCE:BTCUSDT',
            source: source,
            height: 275,
            onWitnessCommitted: pins.add,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    Finder k(String suffix) => find.byKey(Key('preview34-kagi-$suffix'));
    Future<void> step(String direction) async {
      final button = k('step-leg-$direction');
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
    }
    expect(t.widget<Text>(k('market')).data, 'Original market close: 211.0');
    expect(t.widget<PreviewAction>(k('step-leg-1')).onPressed, isNull);
    await step('-1');
    expect(t.widget<Text>(k('leg-position')).data, 'Leg 1 of 2');
    expect(t.widget<Text>(k('market')).data, 'Original market close: 107.0');
    expect(t.widget<PreviewAction>(k('step-leg--1')).onPressed, isNull);
    await step('1');
    expect(t.widget<Text>(k('leg-position')).data, 'Leg 2 of 2');
    expect(t.widget<Text>(k('market')).data, 'Original market close: 207.0');
    expect(t.widget<Text>(k('source-time')).data,
        DateTime.fromMillisecondsSinceEpoch(source[4].closeUtcMs, isUtc: true)
            .toIso8601String());
    expect(pins, [source[2], source[4]].map(PineCloseKagi.rawWitness).toList());
    expect(t.takeException(), isNull);
  });

  testWidgets('Arabic 320dp Kagi fits only the visible price band on pan',
      (t) async {
    t.view.physicalSize = const Size(320, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    // Two genuinely distinct witnessed price bands. A missing source
    // interval separates them, so no connector may bridge the price jump.
    final source = <PineChartCandle>[
      for (var i = 0; i < 520; i++)
        i < 300
            ? bar(i, i.isEven ? 100 : 104)
            : bar(i + 3, i.isEven ? 900 : 912),
    ];
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
          body: SingleChildScrollView(
        child: Preview34KagiPanel(
            symbol: 'BINANCE:BTCUSDT', source: source, height: 275),
      )),
    ));
    await t.pumpAndSettle();
    Finder key(String suffix) => find.byKey(Key('preview34-kagi-$suffix'));
    double price(String label) =>
        double.parse(t.widget<Text>(key('axis-$label')).data!);
    expect(t.widget<Text>(key('leg-count')).data, contains('480'));
    expect(price('high'), 912);
    expect(price('low'), 900);
    expect(t.getTopLeft(key('axis')).dx,
        greaterThan(t.getTopLeft(key('event-scroll')).dx));
    expect(Directionality.of(t.element(key('axis-high'))), TextDirection.ltr);
    // Inspect a real event in the new band; panning must not replace it.
    await t.tapAt(t.getTopLeft(key('event-scroll')) + const Offset(80, 80));
    await t.pumpAndSettle();
    final exactUtc = t.widget<Text>(key('source-time')).data;
    final ScrollController position =
        t.widget<SingleChildScrollView>(key('event-scroll')).controller!;
    await t.drag(key('event-scroll'), const Offset(120, 0));
    await t.pumpAndSettle();
    expect(position.offset, greaterThan(0));
    position.jumpTo(position.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(price('high'), 104);
    expect(price('low'), 100);
    expect(t.widget<Text>(key('source-time')).data, exactUtc);
    expect(t.takeException(), isNull);
  });
}
