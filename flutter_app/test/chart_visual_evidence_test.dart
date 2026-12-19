import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/theme/tradelab_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/screens/chart_screen.dart';
import 'package:tradelab_flutter/main.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:tradelab_flutter/chart/drawing_tools_sheet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

ThemeData _evidenceShellTheme(ThemeData theme) {
  TextStyle? font(TextStyle? style) => style?.copyWith(
    fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic']);
  final buttonStyle = theme.filledButtonTheme.style;
  final buttonText = buttonStyle?.textStyle;
  return theme.copyWith(
    textTheme: theme.textTheme.apply(
      fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic']),
    chipTheme: theme.chipTheme.copyWith(labelStyle: font(theme.chipTheme.labelStyle)),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle?.copyWith(
      textStyle: WidgetStateProperty.resolveWith((states) => font(buttonText?.resolve(states)) ??
        const TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'])))),
  );
}

Future<void> loadEvidenceFont(String family, String variable) async {
  final path=Platform.environment[variable];
  if(path==null || !File(path).existsSync()){
    throw StateError('Missing evidence font $variable; do not render placeholder glyphs');
  }
  final bytes=File(path).readAsBytesSync();
  await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

// The picture's timeframe label must agree with every fixture candle.
const _fixtureIntervalsMs = {'1m': 60000, '15m': 900000};

http.Response _evidenceKlines(Uri uri) {
  final interval = uri.queryParameters['interval'];
  final period = _fixtureIntervalsMs[interval];
  if (period == null) {
    throw StateError('No capture fixture for Binance interval: $interval');
  }
  final start = (1700000000000 ~/ period) * period;
  return http.Response(jsonEncode(List.generate(120, (i) {
    final ms = start + i * period;
    final open = 35000 + 60 * math.sin(i * .2) + i;
    final close = open + (i.isEven ? 15 : -12);
    return [ms, open.toStringAsFixed(2), (math.max(open, close) + 8).toStringAsFixed(2),
      (math.min(open, close) - 8).toStringAsFixed(2),
      close.toStringAsFixed(2), (4 + i % 19 + (i % 13 == 0 ? 24 : 0)).toString(), ms + period - 1];
  })), 200);
}

// Test-only store: deliberately isolated from the user's database.
class _EvidenceJournalStore implements PaperJournalStore {
  @override
  Future<List<LedgerEntry>> list(String key) async => [
    LedgerEntry(id: 1, accountKey: key, kind: LedgerKind.deposit,
      timestampMs: 1700000000000, amount: 1000),
    LedgerEntry(id: 2, accountKey: key, kind: LedgerKind.closedTrade,
      timestampMs: 1700003600000, symbol: 'XAUUSD', side: PaperSide.buy,
      quantity: 2, entryPrice: 2000, exitPrice: 2020),
    LedgerEntry(id: 3, accountKey: key, kind: LedgerKind.closedTrade,
      timestampMs: 1700007200000, symbol: 'XAUUSD', side: PaperSide.sell,
      quantity: 1, entryPrice: 2020, exitPrice: 2030),
  ];
  @override
  Future<void> add(LedgerEntry entry) async => throw UnsupportedError('capture only');
  @override
  Future<void> delete(String accountKey, int id) async => throw UnsupportedError('capture only');
  @override
  Future<void> closeTrade(String accountKey, int id,
      {required double exitPrice, required int timestampMs}) async =>
      throw UnsupportedError('capture only');
  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['TRADELAB_CAPTURE_EVIDENCE'] == '1';
  test('render fixtures match the requested timeframe', () {
    for (final entry in _fixtureIntervalsMs.entries) {
      final uri = Uri.https('api.binance.com', '/api/v3/klines',
          {'interval': entry.key});
      final bars = jsonDecode(_evidenceKlines(uri).body) as List;
      final first = bars.first as List;
      final second = bars[1] as List;
      expect((first[0] as int) % entry.value, 0);
      expect((second[0] as int) - (first[0] as int), entry.value);
      expect((first[6] as int) - (first[0] as int), entry.value - 1);
    }
  });
  setUpAll(() async {
    if (!enabled) return;
    await loadEvidenceFont('Roboto','EVIDENCE_ROBOTO');
    await loadEvidenceFont('Noto Sans Arabic','EVIDENCE_ARABIC');
    await loadEvidenceFont('MaterialIcons','EVIDENCE_ICONS');
  });
  for (final (dark, arabic) in [(false, true), (true, true), (false, false), (true, false)]) {
    testWidgets('capture complete redesigned application shell dark=$dark arabic=$arabic', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final market = MarketController(clock: () => DateTime.utc(2026, 12, 7, 12),
          api: MarketApi(client: MockClient((request) async {
        if (request.url.path == '/api/v3/klines') {
          if (request.url.queryParameters['interval'] == '1d') {
            final open = DateTime.utc(2026, 12, 6).millisecondsSinceEpoch;
            final symbol = request.url.queryParameters['symbol'];
            final close = symbol == 'BTCUSDT' ? '34900.00' : '2100.00';
            return http.Response(jsonEncode([[open, close, close, close, close,
              '1', open + 86400000 - 1]]), 200);
          }
          return _evidenceKlines(request.url);
        }
        if (request.url.path == '/api/v3/ticker/price') {
          final code = request.url.queryParameters['symbol'];
          final prices = {'BTCUSDT': '35048.69', 'ETHUSDT': '2015.44'};
          if (prices.containsKey(code)) {
            return http.Response(jsonEncode({'symbol': code, 'price': prices[code]}), 200);
          }
        }
        return http.Response('{"error":"offline test fixture"}', 503);
      })));
      addTearDown(market.dispose);
      final journal = PaperJournalController(store: _EvidenceJournalStore());
      addTearDown(journal.dispose);
      const key = Key('full-shell-evidence');
      final theme = dark ? TradeTheme.dark() : TradeTheme.light();
      await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        locale: Locale(arabic ? 'ar' : 'en'), supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        theme: _evidenceShellTheme(theme),
        builder: (context, child) => Directionality(
          textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
          child: child ?? const SizedBox.shrink()),
        home: TradeLabShell(controller: market, journal: journal,
          darkMode: dark, onDarkModeChanged: (_) {}),
      )));
      await tester.pumpAndSettle();
      final dir = Directory('build/chart_visual_evidence')..createSync(recursive: true);
      Future<void> capture(String screen) async {
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          } finally { image.dispose(); }
        });
        File('${dir.path}/shell-${dark ? "dark" : "light"}${arabic ? "" : "-en"}-$screen.png').writeAsBytesSync(bytes!);
      }
      final nav = find.byKey(const Key('trade-shell-navigation'));
      final watchTab = find.byKey(const ValueKey('trade-shell-tab-0'));
      final accountTab = find.byKey(const ValueKey('trade-shell-tab-3'));
      final tabCenters = tester.getCenter(watchTab).dx - tester.getCenter(accountTab).dx;
      expect(arabic ? tabCenters : -tabCenters, greaterThan(0));
      expect(tester.getSize(watchTab).height, greaterThanOrEqualTo(48));
      expect(find.descendant(of: nav, matching: find.text(arabic ? 'رسوم بيانية' : 'Chart')),
          findsOneWidget);
      expect(find.byKey(const Key('chart-source-empty')).hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('chart-empty-choose-symbol')).hitTestable(), findsOneWidget);
      await capture('no-feed-chart');
      if (!arabic) {
        await capture('chart');
        await tester.tap(watchTab);
        await tester.pumpAndSettle();
        await capture('watchlist');
        await tester.tap(accountTab);
        await tester.pumpAndSettle();
        expect(find.text('Read-only mode'), findsOneWidget);
        await capture('account');
        return;
      }
      await tester.tap(find.byKey(const Key('chart-empty-choose-symbol')));
      await tester.pumpAndSettle();
      await capture('symbol-picker');
      await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
      await tester.pumpAndSettle();
      await capture('symbol-search');
      await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
      await tester.pumpAndSettle();
      await capture('chart');
      for (final (label, screen) in [('قائمة المراقبة', 'watchlist'), ('النتائج', 'results'), ('الحساب', 'account')]) {
        await tester.tap(find.descendant(of: find.byKey(const Key('trade-shell-navigation')), matching: find.text(label)));
        await tester.pumpAndSettle();
        if (screen == 'results') {
          expect(journal.error, isNull);
          final profit = find.byKey(const Key('results-net-profit-value'));
          final curve = find.byKey(const Key('results-balance-curve'));
          final positions = find.text('المراكز التجريبية المفتوحة');
          expect(tester.widget<Text>(profit).data, '+30.00 USD');
          final curveTop = tester.getTopLeft(curve).dy;
          expect(curveTop, lessThan(tester.getTopLeft(find.byKey(const Key('trade-shell-navigation'))).dy));
          if (positions.evaluate().isNotEmpty) {
            expect(curveTop, lessThan(tester.getTopLeft(positions).dy));
          }
        }
        await capture(screen);
        if (screen == 'watchlist') {
          await tester.tap(find.byTooltip('تحديث أسعار السوق'));
          await tester.pumpAndSettle();
          final order = find.byKey(const Key('watchlist-price-sort'));
          await tester.tap(order);
          await tester.pumpAndSettle();
          expect(find.text('35048.69'), findsOneWidget);
          expect(find.text('2015.44'), findsOneWidget);
          expect(find.text('+148.69 (+0.43%)'), findsOneWidget);
          expect(find.text('-84.56 (-4.03%)'), findsOneWidget);
          expect(tester.getTopLeft(find.byKey(const Key('watchlist-row-BTCUSDT'))).dy,
            lessThan(tester.getTopLeft(find.byKey(const Key('watchlist-row-XAUUSD'))).dy));
          await capture('watchlist-sorted-prices');
        }
      }
    }, skip: !enabled);
  }
  for (final width in [320.0, 390.0]) {
    for (final dark in [false, true]) {
      testWidgets('capture actual chart render and touch states $width dark=$dark',
          (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = MockClient((request) async {
          if (request.url.path == '/api/v3/klines') {
            return _evidenceKlines(request.url);
          }
          return http.Response('{"error":"offline test fixture"}',503);
        });
        final market = MarketController(api: MarketApi(client:client));
        addTearDown(market.dispose);
        const key=Key('visual-evidence-root');
        await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner:false,
          locale:const Locale('ar'),
          supportedLocales:const [Locale('ar'),Locale('en')],
          localizationsDelegates:const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: _evidenceShellTheme(dark ? TradeTheme.dark() : TradeTheme.light()),
          builder:(context,child)=>Directionality(textDirection:TextDirection.rtl,
            child:child??const SizedBox.shrink()),
          home:RepaintBoundary(key:key,child:Scaffold(body:ChartScreen(
            controller:market)))));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('symbol-picker')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('chart-source-empty')),findsNothing);
        final chart=find.byKey(const Key('chart-gesture-area'));
        ChartViewport viewport(){
          final dynamic painter=tester.widget<CustomPaint>(find.descendant(
              of:chart,matching:find.byType(CustomPaint)).first).painter;
          return painter.viewport as ChartViewport;
        }
        final dir=Directory('build/chart_visual_evidence')..createSync(recursive:true);
        final prefix='${width.toInt()}-${dark?"dark":"light"}';
        final evidence=<Map<String,Object>>[];
        Future<void> capture(String phase) async {
          final v=viewport();
          final boundary=tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
          final bytes=await tester.runAsync(() async {
            final image=await boundary.toImage(pixelRatio:2);
            try {
              final data=await image.toByteData(format:ui.ImageByteFormat.png);
              return data!.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes);
            } finally {image.dispose();}
          });
          expect(bytes,isNotNull);
          final name='$prefix-$phase.png';
          File('${dir.path}/$name').writeAsBytesSync(bytes!);
          final pricePane = tester.getRect(chart);
          final rail = tester.getRect(find.byKey(const Key('chart-drawing-rail')));
          final status = tester.getRect(find.byKey(const Key('chart-feed-status-badge')));
          final wave = tester.getRect(find.byKey(const Key('chart-wave-badge')));
          final shared = find.byKey(const Key('chart-shared-time-ruler'));
          final hasStudies = shared.evaluate().isNotEmpty;
          // Flutter layout uses doubles; accept rounding noise only,
          // not a measurable reduction of the required clearance.
          expect(pricePane.bottom - rail.bottom + 1e-9,
            greaterThanOrEqualTo(hasStudies ? 8 : 32));
          expect(status.right, lessThanOrEqualTo(wave.left));
          evidence.add({'file':name,'phase':phase,'barWidth':v.barWidth,
            'rail_clearance_dp':pricePane.bottom-rail.bottom,
            'status_left_dp':status.left,'wave_left_dp':wave.left,
            'shared_ruler':hasStudies,
            'scrollBars':v.scrollBars,'logicalWidth':pricePane.width,'logicalHeight':844,
            'pixelRatio':2,'theme':dark?'dark':'light'});
        }
        Future<void> captureRoute(String phase,String boundaryKey) async {
          final boundary=tester.renderObject<RenderRepaintBoundary>(
            find.byKey(Key(boundaryKey)));
          final bytes=await tester.runAsync(()async{
            final image=await boundary.toImage(pixelRatio:2);
            try{
              final png=await image.toByteData(format:ui.ImageByteFormat.png);
              return png!.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes);
            }finally{image.dispose();}
          });
          expect(bytes,isNotNull);
          final name='$prefix-$phase.png';
          File('${dir.path}/$name').writeAsBytesSync(bytes!);
          evidence.add({'file':name,'phase':phase,'route':boundaryKey,
            'logicalWidth':width,'logicalHeight':844,'pixelRatio':2,
            'theme':dark?'dark':'light'});
        }
        double contrast(Color a,Color b){
          final x=a.computeLuminance(),y=b.computeLuminance();
          return (math.max(x,y)+.05)/(math.min(x,y)+.05);
        }
        final provenance=tester.widget<Text>(find.byKey(const Key('chart-provenance-header')));
        expect(contrast(provenance.style!.color!,
          (dark?TradeTheme.dark():TradeTheme.light()).colorScheme.surface),
          greaterThanOrEqualTo(4.5),reason:'Verified-source label must remain readable');
        final railGlyphs = tester.widgetList<CustomPaint>(find.descendant(
          of: find.byKey(const Key('chart-drawing-rail')), matching: find.byType(CustomPaint)))
          .map((widget) => widget.painter).whereType<DrawingToolGlyphPainter>();
        expect(railGlyphs, isNotEmpty);
        for (final glyph in railGlyphs) {
          expect(contrast(glyph.ink, glyph.anchorFill), greaterThanOrEqualTo(4.5),
            reason: 'Drawing rail must stay readable in both themes');
        }
        await capture('initial');
        final indicatorButton = find.byKey(const Key('chart-header-indicator-action'));
        final volumeToggle = find.byKey(const Key('analysis-source-volume-toggle'));
        Future<void> toggleVolume() async {
          await tester.ensureVisible(indicatorButton);
          await tester.tap(indicatorButton);
          await tester.pumpAndSettle();
          await tester.ensureVisible(volumeToggle);
          await tester.tap(volumeToggle);
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        dynamic pricePainter() => tester.widget<CustomPaint>(find.descendant(
            of: chart, matching: find.byType(CustomPaint)).first).painter;
        final scaleBefore = pricePainter().priceScale;
        await toggleVolume();
        expect(pricePainter().volumeLabel, 'حجم التداول');
        expect(pricePainter().closedVolumeCount, greaterThan(0));
        expect(pricePainter().priceScale.minimum, scaleBefore.minimum);
        expect(pricePainter().priceScale.maximum, scaleBefore.maximum);
        await capture('source-volume');
        await toggleVolume();
        expect(pricePainter().volumeLabel, isNull);
        final railToggle=find.byKey(const Key('chart-toggle-drawing-rail'));
        final railViewport=viewport();
        await tester.tap(railToggle);await tester.pumpAndSettle();
        expect(find.byKey(const Key('chart-drawing-rail')),findsNothing);
        expect(viewport(),railViewport);
        expect(tester.takeException(),isNull);
        await captureRoute('rail-collapsed','visual-evidence-root');
        await tester.tap(railToggle);await tester.pumpAndSettle();
        expect(find.byKey(const Key('chart-drawing-rail')),findsOneWidget);
        expect(viewport(),railViewport);
        final rect=tester.getRect(chart);
        final center=Offset(rect.left+(rect.width-61)*.55,rect.center.dy);
        final first=viewport();
        await tester.timedDragFrom(center,const Offset(85,0),
          const Duration(milliseconds:700));
        await tester.pumpAndSettle();
        expect(viewport().scrollBars,isNot(first.scrollBars));
        await capture('pan');
        final widthBeforeResize = rect.width - 61;
        final beforeResize = viewport();
        final dynamic resizePainter = tester.widget<CustomPaint>(find.descendant(
          of: chart, matching: find.byType(CustomPaint)).first).painter;
        final int resizeCandleCount = resizePainter.candles.length as int;
        final centerBeforeResize = beforeResize.indexAt(x: widthBeforeResize / 2,
          plotWidth: widthBeforeResize, candleCount: resizeCandleCount);
        expect(centerBeforeResize, isNotNull);
        await tester.binding.setSurfaceSize(Size(width + 56, 844));
        await tester.pumpAndSettle();
        final resizedWidth = tester.getRect(chart).width - 61;
        expect(viewport().indexAt(x: resizedWidth / 2, plotWidth: resizedWidth,
          candleCount: resizeCandleCount), centerBeforeResize);
        expect(viewport().barWidth, beforeResize.barWidth);
        await capture('historical-width-resize');
        evidence.last['centerCandleIndexBeforeResize'] = centerBeforeResize!;
        evidence.last['centerCandleIndexAfterResize'] = viewport().indexAt(
          x: resizedWidth / 2, plotWidth: resizedWidth, candleCount: resizeCandleCount)!;
        await tester.binding.setSurfaceSize(Size(width, 844));
        await tester.pumpAndSettle();
        expect(viewport().scrollBars, closeTo(beforeResize.scrollBars, 1e-7));
        final beforeZoom=viewport().barWidth;
        final left=await tester.startGesture(center-const Offset(30,0),pointer:1);
        final right=await tester.startGesture(center+const Offset(30,0),pointer:2);
        await tester.pump();
        for(var i=0;i<8;i++){
          await left.moveBy(const Offset(-5,0));
          await right.moveBy(const Offset(5,0));
          await tester.pump(const Duration(milliseconds:16));
        }
        await left.up();await right.up();
        await tester.pumpAndSettle();
        expect(viewport().barWidth,greaterThan(beforeZoom));
        await capture('pinch');
        if (width == 390) {
          await tester.longPress(find.byKey(const Key('chart-price-axis-gesture')));
          await tester.pumpAndSettle();
          final state = find.byKey(const Key('price-axis-range-state'));
          expect(state.hitTestable(), findsOneWidget);
          expect(tester.widget<Text>(state).data,
              anyOf('مدى تلقائي', 'Automatic range'));
          await capture('price-scale-menu');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(state, findsNothing);
        }
        final timeAxis = find.byKey(const Key('chart-time-axis-gesture'));
        final timeRect = tester.getRect(timeAxis);
        final preAxis = viewport().barWidth;
        await tester.dragFrom(Offset(timeRect.left + 80, timeRect.center.dy), const Offset(-55, 0));
        await tester.pumpAndSettle();
        expect(viewport().barWidth, lessThan(preAxis));
        await capture('time-axis-zoom');
        await tester.tap(find.byKey(const Key('chart-header-indicator-action')));
        await tester.pumpAndSettle();
        final picker = find.byKey(const Key('analysis-native-study-picker'));
        await tester.ensureVisible(picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('MACD 12/26/9').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('RSI 14').last);
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        final macd = find.byKey(const Key('chart-native-study-pane-macd'));
        expect(macd, findsOneWidget);
        expect(find.byKey(const Key('chart-shared-time-ruler')), findsOneWidget);
        await capture('studies');
        final indicators=find.byKey(const Key('chart-header-indicator-action'));
        await tester.tap(indicators);
        await tester.pumpAndSettle();
        final eye=find.byKey(const Key('study-visibility-macd'));
        await tester.ensureVisible(eye);
        await tester.tap(eye);
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(macd,findsNothing);
        await capture('study-hidden');
        await tester.tap(indicators);
        await tester.pumpAndSettle();
        final show=find.byKey(const Key('study-show-all'));
        await tester.ensureVisible(show);
        await tester.tap(show);
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(macd,findsOneWidget);
        await capture('studies-restored');
        final handle = find.byKey(const Key('chart-study-resize-handle'));
        await tester.drag(handle, const Offset(0, -30));
        await tester.pumpAndSettle();
        await capture('studies-resized');
        final paneGrip=find.byKey(const Key('study-pane-resize-macd'));
        final paneFrame=find.byKey(const Key('study-pane-frame-macd'));
        final initialHeight=tester.getSize(paneFrame).height;
        await tester.drag(paneGrip,const Offset(0,22));
        await tester.pumpAndSettle();
        expect(tester.getSize(paneFrame).height,greaterThan(initialHeight));
        await capture('study-individual-height');
        await tester.ensureVisible(paneGrip);
        await tester.tap(paneGrip);
        await tester.pump(const Duration(milliseconds:70));
        await tester.tap(paneGrip);
        await tester.pumpAndSettle();
        expect(tester.getSize(paneFrame).height,closeTo(initialHeight,.01));
        final studyAxis = find.byKey(const Key('study-axis-macd'));
        await tester.drag(studyAxis,const Offset(0,-24));
        await tester.pumpAndSettle();
        expect(tester.widget<ChartStudyPane>(macd).scaleTransform.factor,lessThan(1));
        await capture('study-axis-zoom');
        await tester.tap(studyAxis);
        await tester.pump(const Duration(milliseconds:70));
        await tester.tap(studyAxis);
        await tester.pumpAndSettle();
        expect(tester.widget<ChartStudyPane>(macd).scaleTransform.factor,1);
        await capture('study-axis-reset');
        final gesture = await tester.startGesture(tester.getCenter(macd));
        await tester.pump(const Duration(milliseconds: 650));
        expect(tester.widget<ChartStudyPane>(macd).crosshairX, isNotNull);
        await capture('study-crosshair');
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.widget<ChartStudyPane>(macd).crosshairX, isNotNull);
        await capture('study-crosshair-retained');
        await tester.tap(macd);
        await tester.pumpAndSettle();
        expect(tester.widget<ChartStudyPane>(macd).crosshairX, isNull);
        await capture('study-crosshair-dismissed');
        final data=find.byTooltip('نافذة البيانات');
        await tester.ensureVisible(data);
        await tester.tap(data);
        await tester.pumpAndSettle();
        await captureRoute('data-window','chart-data-evidence-root');
        final range=find.byKey(const Key('chart-data-range'));
        expect(range,findsOneWidget);
        await tester.tap(range);
        await tester.pumpAndSettle();
        final copy=find.byKey(const Key('chart-range-copy'));
        final rangeScroll = find.descendant(
          of: find.byKey(const Key('chart-range-evidence-root')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        );
        expect(rangeScroll, findsOneWidget);
        await tester.scrollUntilVisible(copy, 150, scrollable: rangeScroll);
        expect(copy.hitTestable(), findsOneWidget);
        expect(tester.widget<FilledButton>(copy).onPressed,isNotNull);
        await captureRoute('data-range','chart-range-evidence-root');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.takeException(),isNull);

        // Real two-finger gestures, followed by the live-edge action, must
        // not leave the narrow price pane with only the right padding.
        final endRect = tester.getRect(chart);
        final plotWidth = endRect.width - 61;
        final endCenter = Offset(endRect.left + plotWidth * .56, endRect.center.dy);
        for (var zoom = 0; zoom < 3 && viewport().barWidth < 29.9; zoom++) {
          final a = await tester.startGesture(endCenter - const Offset(18, 0), pointer: 21);
          final b = await tester.startGesture(endCenter + const Offset(18, 0), pointer: 22);
          await tester.pump();
          for (var i = 0; i < 8; i++) {
            await a.moveBy(const Offset(-5, 0));
            await b.moveBy(const Offset(5, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await a.up();
          await b.up();
          await tester.pumpAndSettle();
        }
        expect(viewport().barWidth, greaterThanOrEqualTo(29.9));
        final latest = find.byTooltip('العودة إلى أحدث شمعة');
        await tester.ensureVisible(latest);
        await tester.tap(latest);
        await tester.pumpAndSettle();
        expect(viewport().scrollBars, 0);
        final dynamic painter = tester.widget<CustomPaint>(find.descendant(
          of: chart, matching: find.byType(CustomPaint)).first).painter;
        final int count = painter.candles.length as int;
        final visible = viewport().visibleIndices(plotWidth: plotWidth,
          candleCount: count, overdraw: 0);
        expect(visible.$2, count);
        expect(visible.$2 - visible.$1, greaterThanOrEqualTo(3));
        await capture('maximum-zoom-latest');
        evidence.last['visibleSourceCandles'] = visible.$2 - visible.$1;
        evidence.last['sourceCandleCount'] = count;

        await tester.timedDragFrom(endCenter, const Offset(95, 0),
          const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        final beforeReset = viewport();
        expect(beforeReset.scrollBars, greaterThan(0));
        final centerBeforeReset = beforeReset.indexAt(x: plotWidth / 2,
          plotWidth: plotWidth, candleCount: count);
        expect(centerBeforeReset, isNotNull);
        await capture('time-reset-before');
        final ruler = tester.getRect(timeAxis);
        final resetPoint = Offset(ruler.left + 90, ruler.center.dy);
        await tester.tapAt(resetPoint);
        await tester.pump(const Duration(milliseconds: 70));
        await tester.tapAt(resetPoint);
        await tester.pumpAndSettle();
        final centerAfterReset = viewport().indexAt(x: plotWidth / 2,
          plotWidth: plotWidth, candleCount: count);
        expect(centerAfterReset, centerBeforeReset);
        expect(viewport().barWidth, ChartViewport.defaultBarWidth);
        await capture('time-reset-after');
        evidence.last['centerCandleIndexBeforeReset'] = centerBeforeReset!;
        final selectedIndex = centerAfterReset!;
        evidence.last['centerCandleIndexAfterReset'] = selectedIndex;
        final beforeLiveDate = viewport();
        final go = find.byTooltip('الانتقال إلى تاريخ');
        await tester.ensureVisible(go);
        await tester.tap(go);
        await tester.pumpAndSettle();
        final liveDateStart = find.byKey(const Key('chart-go-replay-at-time'));
        await tester.ensureVisible(liveDateStart);
        await tester.tap(liveDateStart);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('replay-time-first')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('replay-time-close')), findsOneWidget);
        expect(viewport(), same(beforeLiveDate));
        await captureRoute('live-replay-date-preview', 'replay-time-dialog-evidence');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('replay-play-pause')), findsNothing);
        final chooseStart = find.byTooltip('اختيار بداية Replay من الشارت');
        await tester.ensureVisible(chooseStart);
        await tester.tap(chooseStart);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('replay-anchor-picker')), findsOneWidget);
        await capture('replay-pick-start');
        final pickBounds = tester.getRect(chart);
        final anchorX = viewport().chartX(index: selectedIndex,
          candleCount: count, plotWidth: plotWidth);
        await tester.tapAt(Offset(pickBounds.left + anchorX, pickBounds.center.dy));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
        final dynamic replayPainter = tester.widget<CustomPaint>(find.descendant(
          of: chart, matching: find.byType(CustomPaint)).first).painter;
        expect(replayPainter.candles.length, selectedIndex + 1);
        await capture('replay-picked-anchor');
        evidence.last['selectedCandleIndex'] = selectedIndex;
        evidence.last['revealedCandles'] = replayPainter.candles.length as int;
        final replayBar = find.byKey(const Key('replay-compact-bar'));
        expect(tester.getSize(replayBar).height, 49);
        expect(find.byKey(const Key('replay-practice-order')), findsNothing);
        evidence.last['replayBarHeightDp'] = tester.getSize(replayBar).height;
        evidence.last['pricePaneHeightDp'] = tester.getSize(chart).height;
        await tester.tap(find.byKey(const Key('replay-pick-in-session')));
        await tester.pumpAndSettle();
        expect(find.text('المس شمعة ظاهرة لتعود إليها.'), findsOneWidget);
        final earlier = selectedIndex - 5;
        final currentBounds = tester.getRect(chart);
        final earlierX = viewport().chartX(index: earlier,
          candleCount: selectedIndex + 1, plotWidth: plotWidth);
        final target = Offset(currentBounds.left + earlierX, currentBounds.center.dy);
        final hover = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
        final cutLine = find.byKey(const Key('replay-cut-line'));
        final blank = Offset(currentBounds.right - 64, currentBounds.center.dy);
        await hover.addPointer(location: blank);
        await hover.moveTo(blank - const Offset(1, 0));
        await tester.pumpAndSettle();
        expect(cutLine, findsNothing, reason: 'No Replay marker in future whitespace');
        await hover.moveTo(target + const Offset(2, 0));
        await tester.pumpAndSettle();
        expect(cutLine, findsOneWidget);
        expect(tester.getCenter(cutLine).dx, closeTo(target.dx, 1e-6));
        await capture('replay-reselect');
        await hover.removePointer();
        await tester.tapAt(target);
        await tester.pumpAndSettle();
        expect(cutLine, findsNothing);
        expect(find.byKey(const Key('replay-anchor-picker')), findsNothing);
        final dynamic reseekPainter = tester.widget<CustomPaint>(find.descendant(
          of: chart, matching: find.byType(CustomPaint)).first).painter;
        expect(reseekPainter.candles.length, earlier + 1);
        expect(tester.getSize(replayBar).height, 49);
        await capture('replay-reselected');
        evidence.last['selectedCandleIndex'] = earlier;
        evidence.last['revealedCandles'] = reseekPainter.candles.length as int;
        evidence.last['sourceCandleCount'] = count;


        evidence.last['sourceCandleCount'] = count;


        await tester.tap(find.byKey(const Key('replay-options')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('replay-start-at-time')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('replay-time-first')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('replay-time-observed')), findsOneWidget);
        await captureRoute('replay-start-at-time', 'replay-time-dialog-evidence');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('replay-options')));
        await tester.pumpAndSettle();
        final randomStart = find.byKey(const Key('replay-random-start'));
        expect(randomStart, findsOneWidget);
        await captureRoute('replay-random-start', 'replay-options-evidence');
        await tester.tap(randomStart);
        await tester.pumpAndSettle();
        final dynamic randomPainter = tester.widget<CustomPaint>(find.descendant(
          of: chart, matching: find.byType(CustomPaint)).first).painter;
        expect(randomPainter.candles.length, inInclusiveRange(1, earlier));
        expect(tester.getSize(replayBar).height, 49);
        evidence.last['previouslyRevealed'] = earlier + 1;
        evidence.last['revealedAtRandomStart'] = randomPainter.candles.length as int;
        File('${dir.path}/$prefix.json').writeAsStringSync(jsonEncode({
          'source':'actual TradeLab ChartScreen rendered by Flutter widget test',
          'market_data':'synthetic offline Binance-shaped fixture, not external quotes',
          'fixture_symbol':'BINANCE:BTCUSDT','fixture_interval':'1m',
          'fixture_interval_ms':_fixtureIntervalsMs['1m'],
          'visual_parity_verified':false,'device_fps_verified':false,
          'font_scope':'CI Roboto, Noto Sans Arabic and Flutter MaterialIcons; not native Android font verification',
          'captures':evidence,'git_sha':Platform.environment['GITHUB_SHA'],
        }));
      }, skip: !enabled);
    }
  }
}
