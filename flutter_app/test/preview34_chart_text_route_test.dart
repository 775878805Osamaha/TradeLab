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
  final output = Platform.environment['TRADELAB_CHART_TEXT_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_CHART_TEXT_FONT_DIR'];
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
        'Preview chart draws Chart text and vertical Signpost over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('annotation-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('annotation-full-chart'),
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

      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> tools() =>
          tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      List<PineWitnessTrend> lines() =>
          (tester.widget<CustomPaint>(plot).painter as dynamic).lines
              as List<PineWitnessTrend>;

      await _capture(tester, figure, '$language-390-candles');
      await tools();
      final choice = find.text(ar ? 'نص على الشارت' : 'Chart text');
      expect(choice, findsOneWidget);
      await tap(choice);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      Future<void> fast(double x, double y) async {
        final bounds =
            tester.getRect(find.byKey(const ValueKey('pine-witness-rulers')));
        await tester.tapAt(
            bounds.topLeft + Offset(x * bounds.width, y * bounds.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      final chartText = ar ? 'قمة الشمعة' : 'Candle observation';
      final signText = ar ? 'جلسة الاختبار' : 'Test session';
      Future<void> enter(String note) async {
        await tester.pumpAndSettle();
        await tester.enterText(key('annotation-text-field'), note);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tap(key('annotation-text-apply'));
      }

      await fast(.22, .24);
      await tester.pumpAndSettle();
      await tap(key('annotation-text-cancel'));
      expect(plot, findsNothing);
      await tools();
      await tap(choice);
      await fast(.22, .24);
      await enter(chartText);
      final simple = lines().single;
      expect(simple.kind.name, 'chartText');
      expect(simple.first, simple.last);
      expect(simple.note, chartText);

      await tools();
      await tap(find.text(ar ? 'لافتة عمودية' : 'Signpost'));
      await fast(.59, .65);
      await fast(
          .78, .31); // A lateral tap may change height, never the candle.
      await enter(signText);
      final original = lines().last;
      expect(lines(), hasLength(2));
      expect(original.kind.name, 'signpost');
      expect(original.first.openUtcMs, original.last.openUtcMs);
      expect(original.first.price, isNot(original.last.price));
      expect(original.note, signText);

      Future<void> select(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      await select(1);
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final model = layout.forDrawing(original)!;
      expect(model.first.dx, model.last.dx);
      final start = tester.getTopLeft(plot) + model.last;
      final finger = await tester.startGesture(start);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(4, -8));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      final edited = lines().last;
      expect(edited.first, original.first);
      expect(edited.last.openUtcMs, original.first.openUtcMs);
      expect(edited.last.price, isNot(original.last.price));
      await tap(undo);
      expect(lines().last, same(original));
      await select(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('annotation-edit-text'));
      await enter(ar ? 'جلسة محدّثة' : 'Updated session');
      final amended = lines().last;
      expect(amended.note, isNot(original.note));
      expect(amended.first, original.first);
      expect(amended.last, original.last);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-pattern-dashed'));
      await _capture(tester, figure, '$language-390-annotation-settings');
      await tap(key('drawing-appearance-apply'));
      expect(lines().last.pattern, PineWitnessLinePattern.dashed);
      expect(lines().first, same(simple));
      final before = lines().last;
      await select(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-exact-coordinates'));
      final sharedTime = key('drawing-coordinate-time-0');
      final source = tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final oldIndex = source.indexOf(before.first.openUtcMs);
      expect(oldIndex, greaterThanOrEqualTo(0));
      final utc = source[oldIndex == source.length - 1 ? oldIndex - 1 : oldIndex + 1];
      Future<void> exact(Finder field, String text) async {
        await tester.enterText(field, text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      final newTime = PineDrawingMarketCoordinates.utcLabel(utc);
      await exact(sharedTime, newTime);
      await tap(key('drawing-coordinate-last'));
      expect(key('drawing-coordinate-time-1'), findsNothing);
      expect(tester.widget<TextField>(sharedTime).controller!.text, newTime);
      final labelPrice = key('drawing-coordinate-price-1');
      await exact(labelPrice, before.first.price.toString());
      await tap(key('drawing-coordinate-apply'));
      expect(labelPrice, findsOneWidget);
      expect(lines().last, same(before));
      final price = before.first.price == 108.125 ? 109.125 : 108.125;
      await exact(labelPrice, ar
          ? (price == 108.125 ? '١٠٨٫١٢٥' : '١٠٩٫١٢٥') : price.toString());
      await _capture(tester, figure, '$language-390-shared-signpost-time');
      await tap(key('drawing-coordinate-apply'));
      final changed = lines().last;
      expect(changed.first, (openUtcMs: utc, price: before.first.price));
      expect(changed.last, (openUtcMs: utc, price: price));
      expect(changed.note, before.note);
      expect(changed.pattern, before.pattern);
      const scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final saved = PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope, [changed], source), source).single;
      expect((saved.first, saved.last, saved.note),
          (changed.first, changed.last, changed.note));
      await tap(undo);
      expect(lines().last, same(before));
      await _capture(tester, figure, '$language-390-annotations');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
