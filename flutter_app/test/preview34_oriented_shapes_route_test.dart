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
  final output = Platform.environment['TRADELAB_ORIENTED_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ORIENTED_FONT_DIR'];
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
        'Preview chart draws rotated rectangles and circular annotations over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('oriented-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('oriented-full-chart'),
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
      final box = find.text(ar ? 'مستطيل مائل' : 'Rotated rectangle');
      expect(box, findsOneWidget);
      await tap(box);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      Finder hint(String arabic, String english) =>
          find.text(ar ? arabic : english);
      expect(hint('حدّد الزاوية الأولى', 'Place first corner'), findsOneWidget);
      await place(.17, .38);
      await place(.55, .18);
      expect(
          hint('حدّد عرض المستطيل', 'Place rectangle width'), findsOneWidget);
      await place(.38, .47);
      expect(lines().single.kind.name, 'rotatedRectangle');
      Future<void> chooseObject(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      List<Offset> controls(PineWitnessTrend drawing) {
        final dynamic paint = tester.widget<CustomPaint>(plot).painter;
        final layout = paint.layout as PineWitnessDrawingLayout;
        final dynamic model = layout.forDrawing(drawing)!;
        return model.orientedShape.controls as List<Offset>;
      }

      Future<void> drag(Offset point, Offset step) async {
        final f = await tester.startGesture(tester.getTopLeft(plot) + point);
        for (var i = 0; i < 4; i++) {
          await f.moveBy(step);
          await tester.pump();
        }
        await f.up();
        await tester.pumpAndSettle();
      }

      await chooseObject(0);
      final rectangle = lines().first;
      await drag(controls(rectangle).last, const Offset(0, -14));
      expect(lines().first.first, rectangle.first);
      expect(lines().first.last, rectangle.last);
      expect(lines().first.channelAnchor, isNot(rectangle.channelAnchor));
      await tap(undo);
      expect(lines().single, same(rectangle));

      await chooseObject(0);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-exact-coordinates'));
      await tap(key('drawing-coordinate-basis'));
      expect(find.text(ar ? 'نقطة ضبط العرض' : 'Width anchor'), findsOneWidget);
      Future<void> exactField(String field, String value) async {
        await tester.enterText(key(field), value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      final utc = rectangle.first.openUtcMs;
      await exactField('drawing-coordinate-time-2',
          PineDrawingMarketCoordinates.utcLabel(utc));
      await exactField('drawing-coordinate-price-2', rectangle.first.price.toString());
      await tap(key('drawing-coordinate-apply'));
      expect(key('drawing-coordinate-price-2'), findsOneWidget);
      expect(lines().single, same(rectangle));
      final price = rectangle.first.price + 3.125;
      await exactField('drawing-coordinate-price-2', price.toString());
      await _capture(tester, figure, '$language-390-exact-width');
      await tap(key('drawing-coordinate-apply'));
      final exact = lines().single;
      expect(exact.first, rectangle.first);
      expect(exact.last, rectangle.last);
      expect(exact.channelAnchor, (openUtcMs: utc, price: price));
      expect((controls(exact).last - controls(exact).first).distance, greaterThan(1));
      const scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final source = tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final restored = PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope, [exact], source), source).single;
      expect((restored.first, restored.last, restored.channelAnchor),
          (exact.first, exact.last, exact.channelAnchor));
      await tap(undo);
      expect(lines().single, same(rectangle));

      await tools();
      await tap(find.text(ar ? 'دائرة' : 'Circle'));
      expect(hint('حدّد مركز الدائرة', 'Place circle center'), findsOneWidget);
      await place(.44, .73);
      expect(hint('حدّد نقطة نصف القطر', 'Place radius point'), findsOneWidget);
      await place(.62, .63);
      expect(lines().last.kind.name, 'circle');
      final circle = lines().last;
      await chooseObject(1);
      await drag(controls(circle).first.translate(24, 8), const Offset(11, 0));
      final moved = lines().last;
      expect(moved.first.openUtcMs, greaterThan(circle.first.openUtcMs));
      expect(moved.last.openUtcMs - circle.last.openUtcMs,
          moved.first.openUtcMs - circle.first.openUtcMs);
      await tap(undo);
      expect(lines().last, same(circle));
      await chooseObject(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-pattern-dashed'));
      await _capture(tester, figure, '$language-390-shape-settings');
      await tap(key('drawing-appearance-apply'));
      expect(lines().last.palette, 2);
      expect(lines().last.pattern, PineWitnessLinePattern.dashed);
      await _capture(tester, figure, '$language-390-shapes');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
