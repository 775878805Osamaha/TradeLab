import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_point_figure_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_point_figure_preferences.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

PineChartCandle _row(int n, double close) => PineChartCandle(
      TradeCandle(close, close + 1, close - 1, close),
      1700000100000 + n * 60000,
      1700000100000 + (n + 1) * 60000,
    );

void main() {
  testWidgets(
      'real selector opens X/O chart; settings and exact source selection survive ordinary chart isolation',
      (t) async {
    const root = Key('point-figure-evidence');
    final evidence = Platform.environment['TRADELAB_POINT_FIGURE_EVIDENCE'];
    t.view.physicalSize = const Size(360, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['PointFigureEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final source = [
      for (final (i, price) in [
        100.2,
        101.0,
        105.4,
        102.8,
        102.0,
        100.9,
        104.8,
        108.2,
        105.0,
        104.0,
        111.1,
        106.0,
        110.9,
        106.8,
        103.4,
        108.0,
        102.1,
        105.7
      ].indexed)
        _row(i + (i > 10 ? 3 : 0), price),
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: evidence == null ? null : 'PointFigureEvidence'),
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
    final old = find.byKey(const Key('preview34-canvas-area'));
    final ordinary = t.element(old);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-pointAndFigure'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(old, findsNothing);

    final plot = find.byKey(const Key('preview34-point-figure-plot'));
    final market = find.byKey(const Key('preview34-point-figure-market'));
    final level = find.byKey(const Key('preview34-point-figure-level'));
    final time = find.byKey(const Key('preview34-point-figure-source-time'));
    expect(plot, findsOneWidget);
    final before = t.widget<Text>(market).data;
    final priceBefore = t.widget<Text>(level).data;
    expect(priceBefore, 'Synthetic box level: 103');
    expect(before, 'Original market close: 102.1');

    // Click the first column, six rows down from top=110 at 20dp per cell.
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 130));
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    expect(t.widget<Text>(level).data, 'Synthetic box level: 104');
    expect(
        t.widget<Text>(time).data,
        DateTime.fromMillisecondsSinceEpoch(source[2].closeUtcMs, isUtc: true)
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

    final size = find.byKey(const Key('preview34-point-figure-size'));
    final reversal = find.byKey(const Key('preview34-point-figure-reversal'));
    final apply = find.byKey(const Key('preview34-point-figure-apply'));
    await t.enterText(reversal, '1');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-point-figure-invalid')),
        findsOneWidget);
    expect(t.widget<Text>(level).data, 'Synthetic box level: 104');
    await t.enterText(size, '٢٫٥');
    await t.enterText(reversal, '۲');
    expect(t.widget<TextField>(size).controller!.text, '2.5');
    expect(t.widget<TextField>(reversal).controller!.text, '2');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(
        find.byKey(const Key('preview34-point-figure-invalid')), findsNothing);
    expect(t.widget<Text>(level).data, 'Synthetic box level: 105');
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    final exactTime = t.widget<Text>(time).data;

    await t.enterText(size, '10');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(plot, findsOneWidget);
    expect(market, findsNothing);
    expect(find.byKey(const Key('preview34-point-figure-locate-candle')),
        findsNothing);
    expect(
        find.byKey(const Key('preview34-point-figure-inspection-unavailable')),
        findsOneWidget);
    await t.enterText(size, '1');
    await t.enterText(reversal, '3');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    expect(t.widget<Text>(time).data, exactTime);
    expect(t.widget<Text>(level).data, 'Synthetic box level: 104');
    final pan = find.byKey(const Key('preview34-point-figure-up'));
    await t.ensureVisible(pan);
    await t.tap(pan);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('preview34-point-figure-inspection')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(time).data, exactTime);
    Future<void> inspect(String action) async {
      final target = find.byKey(Key('preview34-point-figure-witness-$action'));
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await inspect('previous');
    expect(t.widget<Text>(market).data, 'Original market close: 101.0');
    expect(t.widget<Text>(level).data, 'Synthetic box level: 101');
    await inspect('next');
    expect(t.widget<Text>(time).data, exactTime);
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    expect(t.widget<Text>(level).data, 'Synthetic box level: 105',
        reason: 'stepping selects the terminal box of this witnessed run');
    final details =
        find.byKey(const Key('preview34-point-figure-column-receipt'));
    await t.ensureVisible(details);
    await t.tap(details);
    await t.pumpAndSettle();
    expect(find.text('Column X 1 · 5 synthetic boxes'), findsOneWidget);
    expect(find.text('Synthetic grid range: 101 – 105'), findsOneWidget);
    for (final (end, raw) in [('first', '101.0'), ('last', '105.4')]) {
      final button = find.byKey(Key('preview34-point-figure-column-$end'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(t.widget<Text>(market).data, 'Original market close: $raw');
    }
    final previousColumn =
        find.byKey(const Key('preview34-point-figure-column-previous'));
    final nextColumn =
        find.byKey(const Key('preview34-point-figure-column-next'));
    expect(t.widget<PreviewAction>(previousColumn).onPressed, isNull);
    await t.ensureVisible(nextColumn);
    await t.tap(nextColumn);
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, 'Original market close: 102.0');
    expect(t.widget<Text>(time).data,
        DateTime.fromMillisecondsSinceEpoch(source[4].closeUtcMs, isUtc: true)
            .toIso8601String());
    await t.ensureVisible(previousColumn);
    await t.tap(previousColumn);
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, 'Original market close: 105.4');
    expect(t.widget<Text>(time).data, exactTime);
    await t.ensureVisible(details);
    await t.tap(details);
    await t.pumpAndSettle();

    await t.ensureVisible(size);
    await t.enterText(size, '2.5');
    await t.enterText(reversal, '2');
    await t.tap(apply);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('preview34-point-figure-zoom-in')));
    await t.pumpAndSettle();
    await t.enterText(size, '999'); // Draft only: not applied.
    expect(t.widget<Text>(time).data, exactTime);
    expect(t.widget<Text>(level).data, 'Synthetic box level: 105');
    final locate =
        find.byKey(const Key('preview34-point-figure-locate-candle'));
    await t.ensureVisible(locate);
    await t.tap(locate);
    await t.pumpAndSettle();
    expect(t.element(old), same(ordinary));
    expect(plot, findsNothing);
    final crosshair = find.byKey(const Key('pine-witness-crosshair'));
    final dynamic painter = t.widget<CustomPaint>(crosshair).painter;
    expect(painter.inspection.value, (index: 2, price: 105.4));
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

    await reopen();
    final applied =
        find.byKey(const Key('preview34-point-figure-applied-grid'));
    expect(t.widget<TextField>(size).controller!.text, '2.5');
    expect(t.widget<TextField>(reversal).controller!.text, '2');
    expect(t.widget<Text>(applied).data, 'Applied grid: Traditional · 2.5');
    expect(find.text('Grid zoom 125%'), findsOneWidget);
    expect(t.widget<Text>(time).data, isNot(exactTime),
        reason: 'no prior candle pin is imported on route reopen');
    symbols.value =
        tradeSymbols.firstWhere((symbol) => symbol.code == 'ETHUSDT');
    await t.pumpAndSettle();
    expect(plot, findsNothing);
    await reopen();
    expect(t.widget<TextField>(size).controller!.text, '1');
    expect(t.widget<TextField>(reversal).controller!.text, '3');
    expect(t.widget<Text>(applied).data, 'Applied grid: Traditional · 1');
    expect(find.text('Grid zoom 100%'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'nine hundred million crossed boxes are renderable as one bounded run',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: Preview34PointFigurePanel(
      symbol: 'BINANCE:BTCUSDT',
      height: 280,
      source: [_row(0, 1), _row(1, 10)],
    )))));
    final plot = find.byKey(const Key('preview34-point-figure-plot'));
    final size = find.byKey(const Key('preview34-point-figure-size'));
    await t.enterText(size, '0.00000001');
    await t.tap(find.byKey(const Key('preview34-point-figure-apply')));
    await t.pumpAndSettle();
    expect(plot, findsOneWidget);
    expect(find.text('Synthetic box level: 10'), findsOneWidget);
    await t.tap(find.byKey(const Key('preview34-point-figure-down')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 130));
    await t.pumpAndSettle();
    expect(find.text('Original market close: 10.0'), findsOneWidget);
    expect(find.text('Synthetic box level: 10'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('two touch zoom anchors the grid without moving the source pin',
      (t) async {
    t.view.physicalSize = const Size(390, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final source = [
      for (var i = 0; i < 96; i++)
        _row(i, i.isEven ? 100 + (i % 6).toDouble() : 145 + (i % 6).toDouble()),
    ];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: Preview34PointFigurePanel(
          symbol: 'BINANCE:BTCUSDT', source: source, height: 350),
    ))));
    await t.pumpAndSettle();
    Finder p(String suffix) =>
        find.byKey(Key('preview34-point-figure-$suffix'));
    final plot = p('plot');
    final text = p('grid-zoom');
    expect(t.widget<Text>(text).data, 'Grid zoom 100%');
    // Pan off the right boundary and choose the middle of the price range.
    for (var i = 0; i < 4; i++) {
      await t.tap(p('older'));
    }
    for (var i = 0; i < 4; i++) {
      await t.tap(p('down'));
    }
    await t.pumpAndSettle();
    final arrival = t.getTopLeft(plot);
    await t.tapAt(arrival + const Offset(110, 150));
    await t.pumpAndSettle();
    final pin = t.widget<Text>(p('source-time')).data;
    final raw = t.widget<Text>(p('market')).data;
    final syntheticBox = t.widget<Text>(p('level')).data;
    dynamic board() => t.widget<CustomPaint>(plot).painter;
    final dynamic before = board();
    final first =
        await t.startGesture(arrival + const Offset(76, 102), pointer: 15);
    final second =
        await t.startGesture(arrival + const Offset(144, 198), pointer: 16);
    await t.pump();
    await first.moveTo(arrival + const Offset(55, 78));
    await second.moveTo(arrival + const Offset(165, 222));
    await t.pump();
    await first.moveTo(arrival + const Offset(37, 55));
    await second.moveTo(arrival + const Offset(183, 245));
    await t.pump();
    await first.up();
    await second.up();
    await t.pumpAndSettle();
    final dynamic after = board();
    expect(after.cell as double, greaterThan(before.cell as double));
    expect(after.columns as int, lessThanOrEqualTo(24));
    expect(after.rows as int, lessThanOrEqualTo(24));
    // Stable center at (110,150), rounding to whole grid slots only.
    expect((after.left as int) + 110 / (after.cell as double),
        closeTo((before.left as int) + 110 / (before.cell as double), 1.1));
    expect((after.top as int) - 150 / (after.cell as double),
        closeTo((before.top as int) - 150 / (before.cell as double), 1.1));
    expect(t.widget<Text>(p('source-time')).data, pin);
    expect(t.widget<Text>(p('market')).data, raw);
    expect(t.widget<Text>(p('level')).data, syntheticBox);
    expect(find.descendant(of: p('zoom-out'), matching: find.text('-')),
        findsOneWidget);
    await t.tap(p('zoom-out'));
    await t.pumpAndSettle();
    expect(board().cell as double, lessThan(after.cell as double));
    expect(t.widget<Text>(p('source-time')).data, pin);
    final leftBeforeDrag = board().left as int;
    await t.drag(plot, const Offset(80, 0));
    await t.pumpAndSettle();
    expect(board().left as int, lessThan(leftBeforeDrag));
    expect(t.widget<Text>(p('source-time')).data, pin);
    expect(t.takeException(), isNull);
  });

  testWidgets('ineligible saved ATR does not overwrite a checked preference',
      (t) async {
    const saved = (atr: true, box: 5.0, atrLength: 14, reversal: 4, zoom: 3);
    final short = [_row(0, 100), _row(1, 104)];
    final good = [for (var i = 0; i < 20; i++) _row(i, 100 + i * 4.0)];
    final prefs = Preview34PointFigurePresets();
    const scope = (symbol: 'BINANCE:BTCUSDT', interval: '15m');
    prefs.commit(scope, saved);
    Future<void> open(List<PineChartCandle> source, String key) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
        body: SingleChildScrollView(
            child: Preview34PointFigurePanel(
          key: ValueKey(key),
          symbol: scope.symbol,
          source: source,
          height: 235,
          preset: prefs.forScope(scope),
          onPresetCommitted: (value) => prefs.commit(scope, value),
        )),
      )));
      await t.pumpAndSettle();
    }

    await open(short, 'short');
    expect(find.byKey(const Key('preview34-point-figure-preset-unavailable')),
        findsOneWidget);
    expect(find.text('Applied grid: Traditional · 1'), findsOneWidget);
    final zoom = find.byKey(const Key('preview34-point-figure-zoom-in'));
    await t.ensureVisible(zoom);
    await t.tap(zoom);
    await t.pumpAndSettle();
    expect(prefs.forScope(scope), saved);
    await open(good, 'extended');
    expect(find.byKey(const Key('preview34-point-figure-preset-unavailable')),
        findsNothing);
    expect(find.textContaining('Applied grid: ATR 14'), findsOneWidget);
    expect(find.text('Grid zoom 125%'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  final receipt = Platform.environment['TRADELAB_COMPARE_PUBLIC_15M_RECEIPT'];
  testWidgets('whole closed BTCUSDT public window uses original tape close',
      (t) async {
    final evidence =
        Platform.environment['TRADELAB_POINT_FIGURE_PUBLIC_EVIDENCE'];
    final archive = jsonDecode(File(receipt!).readAsStringSync()) as Map;
    expect(archive['provider'], 'Binance Spot');
    expect(archive['interval'], '15m');
    final rows = (archive['series'] as Map)['BTCUSDT'] as List;
    expect(rows, hasLength(80));
    final source = [
      for (final row in rows.cast<List>())
        PineChartCandle(
            TradeCandle(
                double.parse(row[2] as String),
                double.parse(row[3] as String),
                double.parse(row[4] as String),
                double.parse(row[5] as String),
                sourceVolume: double.parse(row[6] as String)),
            row[0] as int,
            row[1] as int),
    ];
    t.view.physicalSize = const Size(390, 770);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      for (final (family, path) in [
        ('PointFigureEvidence', 'NotoSans-Regular.ttf'),
        ('sans-serif', 'NotoSans-Regular.ttf'),
        ('PointFigureArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        final raw =
            File('/usr/share/fonts/truetype/noto/$path').readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    const root = Key('public-pnf-root');
    Future<void> pump(String language) => t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(
              fontFamily: evidence == null ? null : 'PointFigureEvidence',
              fontFamilyFallback:
                  evidence == null ? null : const ['PointFigureArabic']),
          home: Preview34HistoricalEventRoute(
            symbol: 'BINANCE:BTCUSDT',
            interval: '15m',
            source: source,
            kind: Preview34HistoricalEventKind.pointAndFigure,
          ),
        )));
    await pump('en');
    await t.pumpAndSettle();
    final size = find.byKey(const Key('preview34-point-figure-size'));
    await t.enterText(size, '100');
    await t.tap(find.byKey(const Key('preview34-point-figure-apply')));
    await t.pumpAndSettle();
    final raw = t
        .widget<Text>(find.byKey(const Key('preview34-point-figure-market')))
        .data!;
    final time = t
        .widget<Text>(
            find.byKey(const Key('preview34-point-figure-source-time')))
        .data!;
    final stamp = DateTime.parse(time).millisecondsSinceEpoch;
    final original = source.singleWhere((bar) => bar.closeUtcMs == stamp);
    expect(raw, 'Original market close: ${original.candle.close}');
    expect(t.takeException(), isNull);
    await t.tap(find.byKey(const Key('preview34-point-figure-zoom-in')));
    await t.pumpAndSettle();
    expect(find.text('Grid zoom 125%'), findsOneWidget);
    expect(
        t
            .widget<Text>(
                find.byKey(const Key('preview34-point-figure-market')))
            .data,
        raw);
    expect(
        t
            .widget<Text>(
                find.byKey(const Key('preview34-point-figure-source-time')))
            .data,
        time);
    Finder p(String suffix) =>
        find.byKey(Key('preview34-point-figure-$suffix'));
    final applied = p('applied-grid');
    expect(t.widget<Text>(applied).data, 'Applied grid: Traditional · 100');
    await t.ensureVisible(p('atr'));
    await t.tap(p('atr'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(applied).data, 'Applied grid: Traditional · 100');
    await t.enterText(p('atr-length'), '1');
    await t.tap(p('apply'));
    await t.pumpAndSettle();
    expect(p('invalid'), findsOneWidget);
    expect(t.widget<Text>(applied).data, 'Applied grid: Traditional · 100');
    expect(t.widget<Text>(p('source-time')).data, time);
    await t.enterText(p('atr-length'), '١٤');
    expect(t.widget<TextField>(p('atr-length')).controller!.text, '14');
    await t.tap(p('apply'));
    await t.pumpAndSettle();
    expect(p('invalid'), findsNothing);
    expect(t.widget<Text>(applied).data, 'Applied grid: ATR 14 · 598.64357143');
    final atrStamp = DateTime.parse(t.widget<Text>(p('source-time')).data!)
        .millisecondsSinceEpoch;
    expect(atrStamp, greaterThan(source[13].closeUtcMs));
    final exact = source.singleWhere((bar) => bar.closeUtcMs == atrStamp);
    expect(t.widget<Text>(p('market')).data,
        'Original market close: ${exact.candle.close}');
    final plot = p('plot');
    final painter = t.widget<CustomPaint>(plot).painter as dynamic;
    final ruler = t.getSize(plot).width -
        (painter.columns as int) * (painter.cell as double);
    expect(ruler, greaterThan(75)); // Old 61dp gutter clipped 8-digit levels.
    final exactAxisLevel =
        painter.model.exactPriceForBox(painter.top) as String;
    expect(exactAxisLevel.split('.').last, hasLength(8));

    Future<void> record(String? file, {bool fromTop = true}) async {
      final scroll = t.state<ScrollableState>(find
          .descendant(
              of: find.byType(SingleChildScrollView),
              matching: find.byType(Scrollable))
          .first);
      if (fromTop) {
        scroll.position.jumpTo(0);
        await t.pumpAndSettle();
        expect(scroll.position.pixels, 0);
        expect(t.getTopLeft(p('mode')).dy,
            lessThan(t.getTopLeft(p('atr-length')).dy));
      }
      if (file == null) return;
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(file).writeAsBytesSync(bytes!);
    }

    await record(evidence);
    await pump('ar');
    await t.pumpAndSettle();
    expect(t.widget<Text>(p('mode')).data, 'النقطة والشكل · 15m');
    expect(t.widget<Text>(p('market')).data,
        'إغلاق السوق الأصلي: ${exact.candle.close}');
    expect(t.widget<TextField>(p('atr-length')).controller!.text, '14');
    await record(evidence?.replaceFirst(RegExp(r'\.png$'), '-AR.png'));
    final receiptAction = p('column-receipt');
    await t.ensureVisible(receiptAction);
    await t.tap(receiptAction);
    await t.pumpAndSettle();
    final observed = <int>[];
    for (final end in ['first', 'last']) {
      final text = t.widget<Text>(p('column-$end-source')).data!.split(' · ');
      final close = DateTime.parse(text.last).millisecondsSinceEpoch;
      final original = source.singleWhere((bar) => bar.closeUtcMs == close);
      expect(double.parse(text.first), original.candle.close);
      observed.add(close);
    }
    expect(observed[0], lessThanOrEqualTo(observed[1]));
    await t.ensureVisible(p('column-last-source'));
    await t.pumpAndSettle();
    await record(evidence?.replaceFirst(RegExp(r'\.png$'), '-Column-AR.png'),
        fromTop: false);
    expect(t.takeException(), isNull);
  }, skip: receipt == null);
}
