import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

PreviewFixture _fixture(TradeSymbol symbol, String interval, bool ar) =>
    PreviewFixture(
      ar ? 'شموع اختبار اصطناعية' : 'Synthetic test candles',
      'BINANCE:${symbol.code}',
      interval,
      [
        for (var i = 0; i < 36; i++)
          PineChartCandle(
            TradeCandle(
              101.0 + i % 9,
              104.0 + i % 9,
              100.0 + i % 9,
              101.5 + i % 9 + (i.isEven ? 1.0 : -1.0),
              sourceVolume: 15.0 + i % 5,
            ),
            1700000000000 + i * 300000,
            1700000000000 + (i + 1) * 300000,
          ),
      ],
      const [],
      null,
    );

Future<void> _capture(WidgetTester tester, Finder boundary, String name) async {
  final output = Platform.environment['TRADELAB_FIB_TIME_FULL_RENDER'];
  if (output == null) return;
  final render = tester.renderObject<RenderRepaintBoundary>(boundary);
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(output).createSync(recursive: true);
  File('$output/$name.png').writeAsBytesSync(bytes!);
}

void main() {
  final fonts = Platform.environment['TRADELAB_FIB_TIME_FONT_DIR'];
  // Load each test font once, before listeners for any rendered widget
  // exist. Per-test loads notify an already built previous route.
  setUpAll(() async {
    final sans = ByteData.sublistView(File(
      'test/fixtures/fonts/TradeLabWitnessSans-Regular.ttf',
    ).readAsBytesSync());
    for (final family in ['sans-serif', 'monospace', 'Roboto']) {
      await (FontLoader(family)..addFont(Future.value(sans))).load();
    }
    if (fonts == null) return;
    for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
      await (FontLoader(name)
            ..addFont(Future.value(ByteData.sublistView(
              File('$fonts/$name.ttf').readAsBytesSync(),
            ))))
          .load();
    }
  });
  for (final ar in [false, true]) {
    testWidgets(
        'Preview chart draws Fibonacci time drawings over synthetic candles (${ar ? 'ar' : 'en'})',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final language = ar ? 'ar' : 'en';
      final locale = Locale(language);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      var marketLoads = 0;
      var accountOpens = 0;
      final figure = find.byKey(const Key('fib-time-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('fib-time-full-chart'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
            ar ? Brightness.dark : Brightness.light,
            fontFamily: fonts == null ? null : 'NotoSans-Regular',
            fontFamilyFallback:
                fonts == null ? null : const ['NotoSansArabic-Regular'],
          ),
          home: Scaffold(
            body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onAccount: () => accountOpens++,
              onImmersive: (_) {},
              loadMarket: (symbol, interval) async {
                marketLoads++;
                return _fixture(symbol, interval, ar);
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final pane = find.byType(PineViewportGesturePane);
      expect(
          tester.widget<PineViewportGesturePane>(pane).candles, hasLength(36));
      final candlePainter = find.descendant(
        of: pane,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter is PineWorkspaceCandlePainter,
        ),
      );
      expect(candlePainter, findsOneWidget);
      final plot = find.descendant(
          of: pane,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                widget.painter.runtimeType.toString() == '_TrendPainter',
          ));
      expect(plot, findsNothing);

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> place(double x, double y) async {
        final bounds =
            tester.getRect(find.byKey(const ValueKey('pine-witness-rulers')));
        await tester.tapAt(
            bounds.topLeft + Offset(bounds.width * x, bounds.height * y));
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
      }

      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> tools() =>
          tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      List<PineWitnessTrend> lines() =>
          (tester.widget<CustomPaint>(plot).painter as dynamic).lines
              as List<PineWitnessTrend>;

      await _capture(tester, figure, '$language-390-candles');
      await tools();
      final zone = find.text(ar ? 'مناطق فيبوناتشي الزمنية' : 'Fib time zone');
      expect(zone, findsOneWidget);
      await tap(zone);
      await place(.16, .22);
      await place(.24, .45);
      expect(lines().single.kind.name, 'fibTimeZone');
      final original = lines().single;
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(find
          .text(ar ? 'تعديل المستويات والأسماء' : 'Edit levels and labels'));
      await tester.enterText(
          key('fib-level-name-0'), ar ? 'البداية' : 'Origin');
      await tap(key('fib-level-apply'));
      expect(lines().single.levels.names.first, ar ? 'البداية' : 'Origin');
      expect(lines().single.levels.ratios.last, 13);
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final times =
          tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final saved = PineDrawingShelfCodec.encode(scope, lines(), times);
      expect(
          PineDrawingShelfCodec.decode(scope, saved, times)
              .single
              .levels
              .ratios
              .last,
          13);
      await _capture(tester, figure, '$language-390-zone');
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(original));
      await tools();
      await tap(
          find.text(ar ? 'فيبوناتشي زمني للاتجاه' : 'Trend-based Fib time'));
      await place(.47, .65);
      await place(.58, .51);
      await place(.75, .71);
      expect(lines().last.kind.name, 'trendFibTime');
      expect(lines().last.channelAnchor, isNotNull);
      expect(lines(), hasLength(2));
      final dynamic paint = tester.widget<CustomPaint>(plot).painter;
      final layout = paint.layout as PineWitnessDrawingLayout;
      final dynamic model = layout.forDrawing(lines().last)!;
      final marks = model.fibTime.marks as List<
          ({
            double index,
            double x,
            double ratio,
            String name,
            bool outsideTape
          })>;
      expect(marks.where((mark) => mark.outsideTape), isNotEmpty);
      await _capture(tester, figure, '$language-390-projection');
      final savedTrend = lines().last;
      final previousBasis = times.indexOf(savedTrend.channelAnchor!.openUtcMs) - 1;
      expect(previousBasis, greaterThanOrEqualTo(0));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-exact-coordinates'));
      await tap(key('drawing-coordinate-basis'));
      await tap(key('drawing-coordinate-previous'));
      await _capture(tester, figure, '$language-390-exact-projection');
      await tap(key('drawing-coordinate-apply'));
      final updated = lines().last;
      expect(updated.channelAnchor!.openUtcMs, times[previousBasis]);
      expect(updated.channelAnchor!.price, savedTrend.channelAnchor!.price);
      expect(updated.first, savedTrend.first);
      expect(updated.last, savedTrend.last);
      final updatedLayout =
          (tester.widget<CustomPaint>(plot).painter as dynamic).layout
              as PineWitnessDrawingLayout;
      final dynamic updatedModel = updatedLayout.forDrawing(updated)!;
      expect(updatedModel.fibTime.marks.firstWhere((dynamic m) => m.ratio == 0).index,
          previousBasis.toDouble());
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().last, same(savedTrend));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
