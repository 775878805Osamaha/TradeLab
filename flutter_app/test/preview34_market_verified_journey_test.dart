import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Finder id(String value) => find.byKey(Key(value));

void main() {
  final path = Platform.environment['TRADELAB_VERIFIED_MARKET_CAPTURE'];
  final render = Platform.environment['TRADELAB_VERIFIED_MARKET_RENDER'];
  final motion = Platform.environment['TRADELAB_VERIFIED_CHART_MOTION'] == '1';

  for (final language in ['ar', 'en']) {
    testWidgets(
        'genuine Binance capture: search → favorite → quote → chart ($language)',
        (t) async {
      final record =
          jsonDecode(File(path!).readAsStringSync()) as Map<String, dynamic>;
      expect(record['format'], 1);
      expect(record['origin'], 'https://data-api.binance.vision');
      final symbol = record['symbol'] as String;
      final timestamp = record['captured_ms'] as int;
      final now = DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true);
      final historyNow = DateTime.fromMillisecondsSinceEpoch(
          (record['history_captured_ms'] as int?) ?? timestamp,
          isUtc: true);

      final catalogWire = (record['catalog'] as Map)['body'];
      final quoteWire =
          (record['quote'] as Map)['body'] as Map<String, dynamic>;
      final kline = record['klines'] as Map;
      final list = PreviewSpotCatalog.decode(
        Uint8List.fromList(utf8.encode(jsonEncode(catalogWire))),
      );
      final choice = list.singleWhere((s) => s.code == symbol);
      final quote = PreviewMarketStat.decode(symbol, quoteWire, timestamp,
          admission: choice);
      expect(quote.rollingWindow, isNotNull);
      expect(quote.book, isNotNull);
      var deliveredCandles = 0;
      final api = Preview34ClosedCandles(
          clock: () => historyNow,
          client: MockClient((request) async {
            expect(request.method, 'GET');
            expect(request.url.host, 'data-api.binance.vision');
            expect(request.url.path, '/api/v3/klines');
            expect(request.url.queryParameters['symbol'], symbol);
            expect(request.url.queryParameters['interval'], '5m');
            expect(request.url.queryParameters['endTime'],
                '${(record['boundary_ms'] as int) - 1}');
            return http.Response(jsonEncode(kline['body']), 200,
                headers: {'date': kline['date'] as String});
          }));
      addTearDown(api.close);
      final verifiedHistory = (await t.runAsync(
        () => preview34LoadMarket(choice, '5m', api),
      ))!;
      expect(verifiedHistory.previewCandles.length, preview34ClosedCandleLimit);

      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 960);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const captureKey = Key('verified-spot-journey-render');
      if (render != null) {
        for (final (name, file) in [
          ('JourneyArabic', Platform.environment['QUANT_AR_FONT']!),
          ('JourneyLatin', Platform.environment['QUANT_EN_FONT']!),
          ('MaterialIcons', Platform.environment['QUANT_ICON_FONT']!),
          ('Roboto', Platform.environment['QUANT_EN_FONT']!),
          ('sans-serif', Platform.environment['QUANT_EN_FONT']!),
          ('monospace', Platform.environment['QUANT_EN_FONT']!),
          ('Noto Sans Arabic', Platform.environment['QUANT_AR_FONT']!),
        ]) {
          final raw = File(file).readAsBytesSync();
          await (FontLoader(name)
                ..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }
      Future<void> capture(String step) async {
        if (render == null) return;
        final root =
            t.renderObject<RenderRepaintBoundary>(find.byKey(captureKey));
        await t.runAsync(() async {
          final shot = await root.toImage();
          try {
            final raw =
                (await shot.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/$language-$step.png').writeAsBytesSync(
                raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes));
          } finally {
            shot.dispose();
          }
        });
      }

      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      final ar = language == 'ar';
      await t.pumpWidget(RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(language),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
            ar ? Brightness.dark : Brightness.light,
            fontFamily: render == null
                ? null
                : ar
                    ? 'JourneyArabic'
                    : 'JourneyLatin',
            fontFamilyFallback:
                render == null ? null : const ['JourneyLatin', 'JourneyArabic'],
          ),
          home: Preview34Shell(
            dark: ar,
            onDark: (_) {},
            locale: Locale(language),
            onLocale: (_) {},
            marketClock: () => now,
            marketRefreshEnabled: true,
            spotCatalogLoader: () async => list,
            statsLoader: (code) async {
              if (code != symbol)
                throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
              return quote;
            },
            marketLoader: (admitted, frame) async {
              expect(admitted.code, symbol);
              expect(frame, '5m');
              deliveredCandles = verifiedHistory.previewCandles.length;
              return verifiedHistory;
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      await tap(id('preview34-tab-3'));
      final search = find.descendant(
          of: id('preview34-markets-browse'), matching: find.byType(TextField));
      await t.enterText(search, 'BINANCE:$symbol');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      expect(id('preview34-markets-row-$symbol'), findsOneWidget);
      expect(t.widget<Text>(id('preview34-markets-price-$symbol')).data,
          quote.compactLast);
      await capture('search-price');
      await tap(id('preview34-markets-watchlists-$symbol'));
      await tap(id('preview34-markets-watchlist-edit-0'));
      await tap(id('preview34-market-category-favorites'));
      expect(id('preview34-markets-row-$symbol'), findsOneWidget);
      await capture('favorite-price');
      await tap(id('preview34-tab-0'));
      await tap(id('preview34-market-favorites-filter'));
      final watchSearch = find.descendant(
        of: id('preview34-market-search-slot'),
        matching: find.byType(TextField),
      );
      await t.enterText(watchSearch, 'BINANCE:$symbol');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      final watchRow = id('preview34-market-row-$symbol');
      expect(watchRow, findsOneWidget);
      await capture('watchlist');
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      await tap(watchRow);
      expect(t.widget<PreviewAction>(id('preview34-symbol')).label, symbol);
      expect(deliveredCandles, preview34ClosedCandleLimit);
      expect(t.takeException(), isNull);
      await capture('chart');
      if (motion) {
        await tap(id('preview34-chart-appearance'));
        await capture('chart-appearance');
        await tap(id('preview34-chart-type-row'));
        await capture('chart-type-picker');
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        final cursor = id('chart-crosshair-keyboard');
        final ruler = id('pine-witness-rulers');
        dynamic rulerDrawing() => t.widget<CustomPaint>(ruler).painter;
        ChartViewport viewport() => rulerDrawing().viewport as ChartViewport;
        ChartPriceScale scale() => rulerDrawing().scale as ChartPriceScale;
        final bounds = t.getRect(cursor);
        var number = 0;
        Future<void> frame() async {
          await t.pump(const Duration(milliseconds: 16));
          await capture('motion-${(number++).toString().padLeft(3, '0')}');
        }

        final start = viewport();
        for (var i = 0; i < 5; i++) {
          await frame();
        }
        final pan = await t.startGesture(bounds.center);
        for (var i = 0; i < 18; i++) {
          await pan.moveBy(const Offset(7, 0),
              timeStamp: Duration(milliseconds: 16 * (i + 1)));
          await frame();
        }
        await pan.up(timeStamp: const Duration(milliseconds: 302));
        for (var i = 0; i < 24; i++) {
          await frame();
        }
        final scroll = viewport().scrollBars;
        expect(scroll, greaterThan(start.scrollBars + 4));

        final first = await t.startGesture(bounds.center - const Offset(40, 0));
        final second =
            await t.startGesture(bounds.center + const Offset(40, 0));
        final width = viewport().barWidth;
        for (var i = 0; i < 20; i++) {
          await first.moveBy(const Offset(-2.5, 0));
          await second.moveBy(const Offset(2.5, 0));
          await frame();
        }
        await second.up();
        await first.up();
        for (var i = 0; i < 8; i++) {
          await frame();
        }
        final zoom = viewport().barWidth;
        expect(zoom, greaterThan(width));

        final y = bounds.top + bounds.height * .36;
        final oldSpan = scale().maximum - scale().minimum;
        final price = await t.startGesture(Offset(bounds.right + 12, y));
        for (var i = 0; i < 14; i++) {
          await price.moveBy(const Offset(0, 5));
          await frame();
        }
        await price.up();
        await frame();
        final newSpan = scale().maximum - scale().minimum;
        expect(newSpan, greaterThan(oldSpan));
        final time =
            await t.startGesture(Offset(bounds.center.dx, bounds.bottom + 8));
        for (var i = 0; i < 12; i++) {
          await time.moveBy(const Offset(-5, 0));
          await frame();
        }
        await time.up();
        await frame();
        final timeWidth = viewport().barWidth;
        expect(timeWidth, lessThan(zoom));

        final chartCrosshair = id('pine-witness-crosshair');
        int? inspection() {
          final dynamic painter = t.widget<CustomPaint>(chartCrosshair).painter;
          final dynamic selection = painter.inspection.value;
          if (selection == null) return null;
          final ({int index, double price}) point =
              selection as ({int index, double price});
          return point.index;
        }

        final touch = await t.startGesture(bounds.center);
        await t.pump(const Duration(milliseconds: 520));
        final original = inspection();
        expect(original, isNotNull);
        for (var i = 0; i < 13; i++) {
          await touch.moveBy(const Offset(6, 1));
          await frame();
        }
        await touch.up();
        expect(inspection(), greaterThan(original!));
        for (var i = 0; i < 10; i++) {
          await frame();
        }

        final moved = inspection()!;
        final semantics = t.ensureSemantics();
        try {
          final semanticsCursor = find.bySemanticsLabel(
              ar ? 'مؤشر الشارت المتقاطع' : 'Chart crosshair');
          expect(semanticsCursor, findsOneWidget);
          final node = t.getSemantics(semanticsCursor);

          expect(node.getSemanticsData().hasAction(ui.SemanticsAction.decrease),
              isTrue);
          final focusChild =
              find.descendant(of: cursor, matching: find.byType(SizedBox));
          Focus.of(t.element(focusChild)).requestFocus();
          await t.pump();
          await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await t.pump();
          expect(inspection(), moved - 1);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          expect(inspection(), isNull);
        } finally {
          semantics.dispose();
        }
        expect(deliveredCandles, preview34ClosedCandleLimit);
        expect(t.takeException(), isNull);
        if (render != null) {
          File('$render/$language-motion.json').writeAsStringSync(jsonEncode({
            'environment':
                'Linux Flutter test; simulated pointer events; not Android',
            'source': 'Unmodified Binance public SOLUSDT data',
            'steps': ['pan', 'pinch', 'price axis', 'time axis', 'crosshair'],
            'frames': number,
            'scrollBarsBefore': start.scrollBars,
            'scrollBarsAfter': scroll,
            'barWidthBeforePinch': width,
            'barWidthAfterPinch': zoom,
            'priceSpanBefore': oldSpan,
            'priceSpanAfter': newSpan,
            'barWidthAfterTimeAxis': timeWidth,
            'inspectedIndexBefore': original,
            'inspectedIndexAfter': moved,
          }));
        }
      }
      await t.pumpWidget(const SizedBox.shrink());
    }, skip: path == null);
  }
}
