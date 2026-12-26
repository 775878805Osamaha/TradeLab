import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/confirmed_line_break.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_preferences.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_line_break.dart';

PineChartCandle row(int n, double price, {bool confirmed = true}) =>
    PineChartCandle(
      TradeCandle(price, price + 1, price - 1, price),
      1700000100000 + n * 60000,
      1700000100000 + (n + 1) * 60000,
      confirmed: confirmed,
    );

class _PageWitness extends NavigatorObserver {
  int pagePushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) pagePushes++;
  }
}

void main() {
  final rawReceipt = Platform.environment['TRADELAB_COMPARE_PUBLIC_15M_RECEIPT'];
  testWidgets('inspects exact original OHLC and UTC on held Binance Line Break',
      (t) async {
    final output = Platform.environment['TRADELAB_LINE_BREAK_RAW_EVIDENCE'];
    final archive = jsonDecode(File(rawReceipt!).readAsStringSync()) as Map;
    expect(archive['provider'], 'Binance Spot');
    expect(archive['interval'], '15m');
    final rows = ((archive['series'] as Map)['BTCUSDT'] as List).cast<List>();
    expect(rows, hasLength(80));
    final source = [
      for (final row in rows)
        PineChartCandle(TradeCandle(
          double.parse(row[2] as String), double.parse(row[3] as String),
          double.parse(row[4] as String), double.parse(row[5] as String),
          sourceVolume: double.parse(row[6] as String),
        ), row[0] as int, row[1] as int),
    ];
    if (output != null) {
      final icon = Platform.environment['TRADELAB_VISUAL_ICON_FONT'];
      for (final (family, path) in [
        ('LineRawLatin', '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf'),
        ('LineRawArabic', '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf'),
        if (icon != null) ('MaterialIcons', icon),
      ]) {
        final bytes = File(path).readAsBytesSync();
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    }
    const root = Key('verified-line-break-raw-proof');
    t.view.physicalSize = const Size(390, 770);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    Finder key(String suffix) => find.byKey(Key('preview34-line-break-$suffix'));
    String text(String suffix) => t.widget<Text>(key(suffix)).data!;
    for (final locale in ['en', 'ar']) {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(RepaintBoundary(key: root, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(fontFamily: output == null ? null : 'LineRawLatin',
          fontFamilyFallback: output == null ? null : const ['LineRawArabic']),
        home: Scaffold(body: Preview34HistoricalEventRoute(
          symbol: 'BINANCE:BTCUSDT', interval: '15m', source: source,
        )),
      )));
      await t.pumpAndSettle();
      expect(key('original-candle'), findsNothing);
      final selectedClose = DateTime.parse(text('source-time')).millisecondsSinceEpoch;
      final raw = source.singleWhere((bar) => bar.closeUtcMs == selectedClose);
      await t.ensureVisible(key('source-details'));
      await t.tap(key('source-details'));
      await t.pumpAndSettle();
      expect(DateTime.parse(text('source-open-time')).millisecondsSinceEpoch, raw.openUtcMs);
      for (final (field, price) in [
        ('open', raw.candle.open), ('high', raw.candle.high),
        ('low', raw.candle.low), ('close', raw.candle.close),
      ]) {
        expect(text('original-$field'), contains('$price'));
      }
      expect(text('market-close'), contains('${raw.candle.close}'));
      if (output != null && locale == 'ar') {
        await t.ensureVisible(key('original-candle'));
        await t.pumpAndSettle();
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
        await t.runAsync(() async {
          final frame = await boundary.toImage();
          try {
            final png = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
            File(output).writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            frame.dispose();
          }
        });
      }
      expect(t.takeException(), isNull);
    }
  }, skip: rawReceipt == null);

  test('optimized extrema match scanning oracle across 1200 source closes', () {
    for (final n in [1, 3, 5, 31]) {
      final rng = Random(12);
      final p = ConfirmedLineBreak(lookback: n, maxLines: 1200);
      final oracle = <(double, double)>[];
      var price = 10000.0;
      p.ingest(closeUtcMs: 1, close: price, confirmed: true);
      final seed = price;
      for (var j = 1; j <= 1200; j++) {
        price += rng.nextInt(19) - 9;
        (double, double)? expected;
        if (oracle.isEmpty) {
          if (price != seed) expected = (seed, price);
        } else {
          final window = oracle.skip(max(0, oracle.length - n));
          final rises = window.every((x) => price > max(x.$1, x.$2));
          final dips = window.every((x) => price < min(x.$1, x.$2));
          final prev = oracle.last;
          if (rises || dips) {
            expected = (
              (prev.$2 > prev.$1) == rises ? prev.$2 : prev.$1,
              price,
            );
          }
        }
        final hit = p.ingest(closeUtcMs: j + 1, close: price, confirmed: true);
        expect(hit == null ? null : (hit.open, hit.close), expected);
        if (expected != null) {
          expect(hit!.sourceOrdinal, j);
          oracle.add(expected);
        }
      }
    }
  });

  test('unconfirmed, ties, and over-capacity are causal and atomic', () {
    final p = ConfirmedLineBreak(lookback: 3, maxLines: 1);
    expect(p.ingest(closeUtcMs: 1, close: 100, confirmed: true), isNull);
    expect(
      () => p.ingest(closeUtcMs: 9, close: 103, confirmed: false),
      throwsFormatException,
    );
    expect(
      p.ingest(closeUtcMs: 2, close: 101, confirmed: true)!.sourceOrdinal,
      1,
    );
    expect(
      () => p.ingest(closeUtcMs: 9, close: 103, confirmed: true),
      throwsFormatException,
    );
    expect(p.ingest(closeUtcMs: 3, close: 101, confirmed: true), isNull);
    expect(p.sourceEvents, 3);
    expect(p.emittedLines, 1);
    final source = [row(0, 100), row(1, 102), row(2, 900, confirmed: false)];
    final shown = PineCloseLineBreak.fromRevealed(
      source,
      2,
      linesToCompare: 3,
      maxLines: 20,
    );
    expect(shown.market, hasLength(2));
    expect(shown.lines.single.close, 102);
    expect(
      () => PineCloseLineBreak.fromRevealed(
        source,
        3,
        linesToCompare: 3,
        maxLines: 20,
      ),
      throwsFormatException,
    );
  });

  test(
    'gaps restart extrema without inventing crossings or resetting caps',
    () {
      final source = [
        row(0, 100),
        row(1, 110),
        row(4, 300),
        row(5, 298),
        row(6, 299),
        row(8, 700, confirmed: false),
      ];
      final model = PineCloseLineBreak.fromRevealed(
        source,
        5,
        linesToCompare: 3,
        maxLines: 2,
      );
      expect(
        model.lines.map((e) => (e.open, e.close, e.sourceOrdinal, e.segment)),
        [(100, 110, 1, 0), (300, 298, 3, 1)],
      );
      expect(model.lines.last.sourceCloseUtcMs, source[3].closeUtcMs);
      expect(model.tape.source, hasLength(5));
      expect(
        () => PineCloseLineBreak.fromRevealed(
          source,
          5,
          linesToCompare: 3,
          maxLines: 1,
        ),
        throwsFormatException,
      );
      final invalid = ConfirmedLineBreak(lookback: 3, maxLines: 2);
      invalid.ingest(closeUtcMs: 1, close: 100, confirmed: true);
      expect(
        () => invalid.ingest(
          closeUtcMs: 4,
          close: 300,
          confirmed: false,
          beginsSegment: true,
        ),
        throwsFormatException,
      );
      final retained = invalid.ingest(
        closeUtcMs: 2,
        close: 110,
        confirmed: true,
      );
      expect(
        (retained!.open, retained.sourceOrdinal, retained.segment),
        (100, 1, 0),
      );
    },
  );

  test('gap metadata is bounded to recent revealed UTC intervals', () {
    final source = [for (var i = 0; i < 35; i++) row(i * 2, 100)];
    final model = PineCloseLineBreak.fromRevealed(source, 34,
        linesToCompare: 3, maxLines: 34);
    expect(model.gapCount, 33);
    expect(model.recentGaps, hasLength(PineCloseLineBreak.gapDisplayLimit));
    expect(model.recentGaps.first, (
      priorCloseUtcMs: source[9].closeUtcMs,
      nextOpenUtcMs: source[10].openUtcMs,
    ));
    expect(model.recentGaps.last.nextOpenUtcMs, source[33].openUtcMs);
    expect(model.lines, isEmpty);
  });

  testWidgets(
      'Line Break explains exact revealed gaps and retires them on rewind',
      (tester) async {
    final fixture = Platform.environment['TRADELAB_GAPS_PUBLIC_LEDGER'];
    final rendering = Platform.environment['TRADELAB_GAPS_RENDER'];
    if (rendering != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      await (FontLoader('NotoSans-Regular')
            ..addFont(Future.value(ByteData.sublistView(raw))))
          .load();
      final arabic =
          File('/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf')
              .readAsBytesSync();
      await (FontLoader('NotoSansArabic-Regular')
            ..addFont(Future.value(ByteData.sublistView(arabic))))
          .load();
    }
    final List<PineChartCandle> candles;
    if (fixture == null) {
      candles = [
        row(0, 100),
        row(1, 110),
        row(4, 300),
        row(5, 298),
        row(6, 250),
      ];
    } else {
      final receipt = jsonDecode(File(fixture).readAsStringSync()) as Map;
      final raw =
          ((receipt['public_window'] as Map)['rows'] as List).cast<List>();
      expect(raw, hasLength(128));
      candles = [
        for (final (i, v) in raw.indexed)
          if (i != 16 && i != 81 && i != 82)
            PineChartCandle(
              TradeCandle(double.parse(v[2]), double.parse(v[3]),
                  double.parse(v[4]), double.parse(v[5]),
                  sourceVolume: double.parse(v[6])),
              v[0],
              v[1],
            ),
      ];
    }
    final prefix = ValueNotifier(candles.length);
    addTearDown(prefix.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const surface = Key('line-break-gap-evidence');
    await tester.pumpWidget(RepaintBoundary(
      key: surface,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light,
            fontFamily: rendering == null ? null : 'NotoSans-Regular',
            fontFamilyFallback:
                rendering == null ? null : const ['NotoSansArabic-Regular']),
        home: Scaffold(
            body: SingleChildScrollView(
          child: ValueListenableBuilder<int>(
            valueListenable: prefix,
            builder: (_, revealed, __) => Preview34LineBreakPanel(
              symbol: fixture == null
                  ? 'Synthetic gap test'
                  : 'BINANCE:BTCUSDT · 1m · Test omissions',
              source: candles,
              revealedSourceCount: revealed,
            ),
          ),
        )),
      ),
    ));
    await tester.pumpAndSettle();
    final gaps = find.byKey(const Key('preview34-line-break-gaps'));
    await tester.tap(gaps);
    await tester.pumpAndSettle();
    final beforeGap = fixture == null ? 1 : 15;
    final next = candles[beforeGap + 1].openUtcMs;
    final gap = find.byKey(ValueKey('preview34-line-break-gap-$next'));
    expect(gap, findsOneWidget);
    final prior = DateTime.fromMillisecondsSinceEpoch(
            candles[beforeGap].closeUtcMs,
            isUtc: true)
        .toIso8601String();
    final nextIso = DateTime.fromMillisecondsSinceEpoch(next, isUtc: true)
        .toIso8601String();
    expect(tester.widget<Text>(gap).data, '$prior  /  $nextIso');
    if (rendering != null) {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(surface));
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return data.buffer
              .asUint8List(data.offsetInBytes, data.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(rendering).writeAsBytesSync(bytes!);
    }
    prefix.value = beforeGap + 1;
    await tester.pumpAndSettle();
    expect(gaps, findsNothing);
    expect(gap, findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('remember only valid Line Break settings in exact bounded scopes', () {
    final prefs = Preview34LineBreakPresets();
    final original = (symbol: 'BINANCE:BTCUSDT', interval: '5m');
    final fifteen = (symbol: original.symbol, interval: '15m');
    final rev = (lookback: 5, zoom: 2);
    prefs.commit(original, rev);
    expect(prefs.forScope(original), rev);
    expect(prefs.forScope(fifteen), preview34DefaultLineBreakPreset);
    expect(prefs.forScope((symbol: 'OTHER:BTCUSDT', interval: '5m')),
        preview34DefaultLineBreakPreset);
    prefs.commit(original, (lookback: 4, zoom: 2));
    expect(prefs.forScope(original), rev);
    prefs.commit(original, (lookback: 5, zoom: 999));
    expect(prefs.forScope(original), rev);
    for (var i = 0; i < Preview34LineBreakPresets.capacity; i++) {
      prefs.commit((symbol: 'BINANCE:S$i', interval: '5m'), rev);
    }
    expect(prefs.forScope(original), preview34DefaultLineBreakPreset);
  });

  testWidgets(
      'an unpinned readout follows only revealed closes; pin stays exact',
      (t) async {
    final source = [row(0, 100), row(1, 104), row(2, 105), row(3, 107)];
    final prefix = ValueNotifier(2);
    addTearDown(prefix.dispose);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: ValueListenableBuilder<int>(
      valueListenable: prefix,
      builder: (_, count, __) => Preview34LineBreakPanel(
          symbol: 'BINANCE:BTCUSDT',
          source: source,
          revealedSourceCount: count),
    )))));
    final raw = find.byKey(const Key('preview34-line-break-market-close'));
    expect(t.widget<Text>(raw).data, 'Original market close: 104.0');
    prefix.value = 3;
    await t.pumpAndSettle();
    expect(t.widget<Text>(raw).data, 'Original market close: 105.0');
    final prior =
        find.byKey(const Key('preview34-line-break-witness-previous'));
    await t.ensureVisible(prior);
    await t.tap(prior);
    await t.pumpAndSettle();
    expect(t.widget<Text>(raw).data, 'Original market close: 104.0');
    prefix.value = 4;
    await t.pumpAndSettle();
    expect(t.widget<Text>(raw).data, 'Original market close: 104.0');
  });

  testWidgets(
    'real chart action opens event renderer and settings preserve source close',
    (t) async {
      final evidence = Platform.environment['TRADELAB_LINE_BREAK_EVIDENCE'];
      if (evidence != null) {
        t.view.physicalSize = const Size(360, 680);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
            .readAsBytesSync();
        await (FontLoader(
          'LineBreakEvidence',
        )..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
        await (FontLoader(
          'sans-serif',
        )..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
      const root = Key('line-break-evidence-root');
      final symbols = ValueNotifier<TradeSymbol?>(null);
      final pageWitness = _PageWitness();
      addTearDown(symbols.dispose);
      final data = [
        for (final (i, v) in [
          100.0,
          105.0,
          110.0,
          102.0,
          99.0,
          96.0,
          98.0,
          106.0,
        ].indexed)
          row(i, v),
      ];
      await t.pumpWidget(
        RepaintBoundary(
          key: root,
          child: MaterialApp(
            navigatorObservers: [pageWitness],
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              fontFamily: evidence == null ? null : 'LineBreakEvidence',
            ),
            home: Scaffold(
              body: Preview34ChartScreen(
                active: true,
                symbols: symbols,
                onAccount: () {},
                onImmersive: (_) {},
                loadMarket: (symbol, interval) async => PreviewFixture(
                  'test',
                  'BINANCE:${symbol.code}',
                  interval,
                  data,
                  const [],
                  null,
                ),
                loadOlderMarket: (symbol, interval, before) async =>
                    PreviewFixture(
                  'test',
                  'BINANCE:${symbol.code}',
                  interval,
                  [],
                  const [],
                  null,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final candleArea = find.byKey(const Key('preview34-canvas-area'));
      final candleElement = t.element(candleArea);
      await t.tap(find.byKey(const Key('preview34-chart-more')));
      await t.pumpAndSettle();
      final type = find.byKey(const Key('preview34-chart-type-row'));
      await t.ensureVisible(type);
      await t.tap(type);
      await t.pumpAndSettle();
      final open = find.byKey(const Key('preview34-type-lineBreak'));
      await t.ensureVisible(open);
      await t.tap(open);
      await t.pumpAndSettle();
      expect(candleArea, findsNothing);
      expect(
        pageWitness.pagePushes,
        1,
        reason: 'the event mode must stay inside the same Advanced Chart page',
      );
      expect(
        find.byKey(const Key('preview34-inline-historical-event')),
        findsOneWidget,
      );
      expect(
        t.element(
          find.byKey(const Key('preview34-canvas-area'), skipOffstage: false),
        ),
        same(candleElement),
      );
      expect(
        find.byKey(const Key('preview34-line-break-mode')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Read-only closed history. Orders, Pine, drawings and Replay are unavailable here.',
        ),
        findsOneWidget,
      );
      final plot = find.byKey(const Key('preview34-line-break-event-plot'));
      expect(plot, findsOneWidget);
      final detail = find.byKey(const Key('preview34-line-break-source-time'));
      final before = t.widget<Text>(detail).data;
      await t.tapAt(t.getTopLeft(plot) + const Offset(9, 60));
      await t.pumpAndSettle();
      expect(t.widget<Text>(detail).data, isNot(before));
      expect(
        t
            .widget<Text>(
              find.byKey(const Key('preview34-line-break-market-close')),
            )
            .data,
        contains('105.0'),
      );
      await t.tap(find.byKey(const Key('preview34-line-break-lookback-1')));
      await t.pumpAndSettle();
      expect(plot, findsOneWidget);
      final pinch = find.byType(Preview34EventAxisPinch);
      await t.tap(find.byKey(const Key('preview34-line-break-zoom-1')));
      await t.pumpAndSettle();
      expect(t.widget<Preview34EventAxisPinch>(pinch).zoom, 2);
      if (evidence != null) {
        final boundary = t.renderObject<RenderRepaintBoundary>(
          find.byKey(root),
        );
        final bytes = await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
          } finally {
            image.dispose();
          }
        });
        File(evidence).writeAsBytesSync(bytes!);
      }
      final selectedUtc = DateTime.parse(t.widget<Text>(detail).data!)
          .millisecondsSinceEpoch;
      final rawIndex = data.indexWhere((c) => c.closeUtcMs == selectedUtc);
      expect(rawIndex, greaterThanOrEqualTo(0));
      final locate = find.byKey(const Key('preview34-line-break-locate-candle'));
      await t.ensureVisible(locate);
      await t.tap(locate);
      await t.pumpAndSettle();
      expect(plot, findsNothing);
      expect(t.element(candleArea), same(candleElement));
      final crosshair = find.byKey(const Key('pine-witness-crosshair'));
      final dynamic painter = t.widget<CustomPaint>(crosshair).painter;
      expect(painter.inspection.value,
          (index: rawIndex, price: data[rawIndex].candle.close));

      await t.tap(find.byKey(const Key('preview34-chart-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(type);
      await t.tap(type);
      await t.pumpAndSettle();
      await t.ensureVisible(open);
      await t.tap(open);
      await t.pumpAndSettle();
      expect(plot, findsOneWidget);
      expect(
          t
              .widget<PreviewAction>(
                  find.byKey(const Key('preview34-line-break-lookback-1')))
              .selected,
          isTrue);
      expect(t.widget<Preview34EventAxisPinch>(pinch).zoom, 2);
      final expectedLatest = PineCloseLineBreak.fromRevealed(data, data.length,
              linesToCompare: 1, maxLines: data.length)
          .lines
          .last
          .sourceCloseUtcMs;
      expect(
          t.widget<Text>(detail).data,
          DateTime.fromMillisecondsSinceEpoch(expectedLatest, isUtc: true)
              .toIso8601String(),
          reason: 'a prior explicit market pin is not persisted across modes');
      symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
      await t.pumpAndSettle();
      expect(plot, findsNothing);
      expect(
        find.byKey(const Key('preview34-inline-historical-event')),
        findsNothing,
        reason: 'changing symbols retires the old source snapshot',
      );
      expect(candleArea, findsOneWidget);
      await t.tap(find.byKey(const Key('preview34-chart-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(type);
      await t.tap(type);
      await t.pumpAndSettle();
      await t.ensureVisible(open);
      await t.tap(open);
      await t.pumpAndSettle();
      expect(
          t
              .widget<PreviewAction>(
                  find.byKey(const Key('preview34-line-break-lookback-3')))
              .selected,
          isTrue);
      expect(t.widget<Preview34EventAxisPinch>(pinch).zoom, 1);
      final back = find.byKey(const Key('preview34-line-break-exit'));
      await t.tap(back);
      await t.pumpAndSettle();
      final rawEthElement = t.element(candleArea);
      await t.tap(find.byKey(const Key('preview34-chart-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(type);
      await t.tap(type);
      await t.pumpAndSettle();
      final kagi = find.byKey(const Key('preview34-type-kagi'));
      await t.ensureVisible(kagi);
      await t.tap(kagi);
      await t.pumpAndSettle();
      final kagiUtc = DateTime.parse(t.widget<Text>(
          find.byKey(const Key('preview34-kagi-source-time'))).data!)
          .millisecondsSinceEpoch;
      final kagiSourceIndex = data.indexWhere((row) => row.closeUtcMs == kagiUtc);
      expect(kagiSourceIndex, greaterThanOrEqualTo(0));
      final locateKagi = find.byKey(const Key('preview34-kagi-locate-candle'));
      await t.ensureVisible(locateKagi);
      await t.tap(locateKagi);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('preview34-kagi-mode')), findsNothing);
      expect(t.element(candleArea), same(rawEthElement));
      final dynamic kagiFocus = t.widget<CustomPaint>(crosshair).painter;
      expect(kagiFocus.inspection.value,
          (index: kagiSourceIndex, price: data[kagiSourceIndex].candle.close));
      expect(pageWitness.pagePushes, 1);
      expect(t.takeException(), isNull);
    },
  );
  test('candle locator rejects same-value replacements and the hidden suffix', () {
    final rows = [for (var i = 0; i < 258; i++) row(i, i + 100.0)];
    final fixture = PreviewFixture('closed', 'BINANCE:BTCUSDT', '1',
        rows, const [], null);
    expect(fixture.ownsConfirmedPreviewCandle(rows.first), isTrue);
    expect(fixture.ownsConfirmedPreviewCandle(rows[255]), isTrue);
    expect(fixture.ownsConfirmedPreviewCandle(rows[256]), isFalse);
    expect(fixture.ownsConfirmedPreviewCandle(row(0, 100)), isFalse);
    expect(fixture.ownsConfirmedPreviewCandle(row(0, 100, confirmed: false)),
        isFalse);
  });
  testWidgets(
    'event-axis zoom changes actual event positions and keeps the same market address',
    (t) async {
      final source = [for (var i = 0; i < 75; i++) row(i, 100.0 + i)];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Preview34LineBreakPanel(
                symbol: 'BINANCE:BTCUSDT',
                source: source,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final plot = find.byKey(const Key('preview34-line-break-event-plot'));
      final scroll = find.byKey(const Key('preview34-line-break-event-scroll'));
      final width = t.getSize(plot).width;
      await t.tapAt(t.getTopLeft(scroll) + const Offset(35, 80));
      await t.pumpAndSettle();
      final detail = find.byKey(const Key('preview34-line-break-source-time'));
      final sourceTime = t.widget<Text>(detail).data;
      await t.tap(find.byKey(const Key('preview34-line-break-zoom-1')));
      await t.pumpAndSettle();
      expect(t.getSize(plot).width, greaterThan(width));
      expect(t.widget<Text>(detail).data, sourceTime);
      await t.tapAt(t.getTopLeft(scroll) + const Offset(100, 80));
      await t.pumpAndSettle();
      expect(t.widget<Text>(detail).data, isNot(sourceTime));
      await t.tap(find.byKey(const Key('preview34-line-break-zoom--1')));
      await t.pumpAndSettle();
      expect(t.getSize(plot).width, width);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'paint axis uses visible confirmed lines and follows historical pan',
    (t) async {
      t.view.physicalSize = const Size(320, 690);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final source = [for (var i = 0; i < 520; i++) row(i, 100.0 + i)];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Preview34LineBreakPanel(
                symbol: 'BINANCE:BTCUSDT',
                source: source,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      double axis(String name) => double.parse(
            t
                .widget<Text>(
                    find.byKey(Key('preview34-line-break-axis-$name')))
                .data!,
          );
      final latest = axis('high'), floor = axis('low');
      expect(latest, 619);
      expect(floor, greaterThan(590));
      expect(latest - floor, lessThan(20));
      final scroll = t.widget<SingleChildScrollView>(
        find.byKey(const Key('preview34-line-break-event-scroll')),
      );
      scroll.controller!.jumpTo(scroll.controller!.position.maxScrollExtent);
      await t.pumpAndSettle();
      expect(axis('low'), 139);
      expect(axis('high'), lessThan(160));
      expect(
        find.text('Original market close: 619.0'),
        findsOneWidget,
        reason:
            'panning rescales the paint but does not invent a different inspection',
      );
      Future<void> inspect(String action) async {
        final target = find.byKey(Key('preview34-line-break-witness-$action'));
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await inspect('previous');
      expect(find.text('Original market close: 618.0'), findsOneWidget);
      expect(axis('high'), 619, reason: 'exact witness is back in view');
      await inspect('next');
      expect(find.text('Original market close: 619.0'), findsOneWidget);
      expect(
        t
            .widget<PreviewAction>(
              find.byKey(const Key('preview34-line-break-witness-next')),
            )
            .onPressed,
        isNull,
      );
      await inspect('latest');
      expect(find.text('Original market close: 619.0'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('lookback cannot silently substitute a different market close', (
    t,
  ) async {
    final source = [
      for (final (i, p) in [
        100.0,
        105.0,
        110.0,
        102.0,
        99.0,
        96.0,
        98.0,
        106.0,
      ].indexed)
        row(i, p),
    ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Preview34LineBreakPanel(
              symbol: 'BINANCE:BTCUSDT',
              source: source,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final one = find.byKey(const Key('preview34-line-break-lookback-1'));
    final three = find.byKey(const Key('preview34-line-break-lookback-3'));
    final plot = find.byKey(const Key('preview34-line-break-event-plot'));
    await t.tap(one);
    await t.pumpAndSettle();
    final model = PineCloseLineBreak.fromRevealed(
      source,
      source.length,
      linesToCompare: 1,
      maxLines: source.length,
    );
    final event = model.lines.indexWhere((line) => line.close == 102);
    expect(event, greaterThanOrEqualTo(0));
    final eventStep = t.getSize(plot).width / model.lines.length;
    await t.tapAt(t.getTopLeft(plot) + Offset((event + .5) * eventStep, 60));
    await t.pumpAndSettle();
    final raw = find.byKey(const Key('preview34-line-break-market-close'));
    final time = find.byKey(const Key('preview34-line-break-source-time'));
    expect(t.widget<Text>(raw).data, 'Original market close: 102.0');
    final addressUtc = t.widget<Text>(time).data;
    await t.tap(three);
    await t.pumpAndSettle();
    expect(plot, findsOneWidget);
    expect(
      find.byKey(const Key('preview34-line-break-inspection-unavailable')),
      findsOneWidget,
    );
    expect(raw, findsNothing);
    await t.tap(one);
    await t.pumpAndSettle();
    expect(t.widget<Text>(raw).data, 'Original market close: 102.0');
    expect(t.widget<Text>(time).data, addressUtc);
  });
}
