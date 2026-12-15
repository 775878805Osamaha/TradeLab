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
  final output = Platform.environment['TRADELAB_ELLIOTT_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ELLIOTT_FONT_DIR'];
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
        'Preview chart creates and edits three manual Elliott wave forms over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('elliott-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('elliott-full-chart'),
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
      final choice =
          find.text(ar ? 'موجة إليوت الدافعة' : 'Elliott impulse wave');
      expect(choice, findsOneWidget);
      await tap(choice);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      Future<void> fast(double x, double y) async {
        final box = tester.getRect(ruler);
        await tester.tapAt(box.topLeft + Offset(x * box.width, y * box.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      await fast(.13, .39);
      await fast(.22, .23);
      await fast(
          .19, .31); // Earlier candle is not accepted as the third pivot.
      expect(find.text(ar ? 'حدّد نقطة الموجة 2' : 'Place wave point 2'),
          findsOneWidget);
      await fast(.30, .32);
      await fast(.40, .13);
      await fast(.51, .25);
      await fast(.64, .16);
      expect(lines().single.kind.name, 'elliottImpulse');
      final impulse = lines().single;
      expect(impulse.extraPathAnchors, hasLength(4));

      await tools();
      await tap(
          find.text(ar ? 'موجة إليوت التصحيحية' : 'Elliott correction wave'));
      for (final (x, y) in [(.29, .41), (.39, .54), (.48, .44), (.60, .53)]) {
        await fast(x, y);
      }
      final correction = lines().last;
      expect(correction.kind.name, 'elliottCorrection');
      expect(correction.extraPathAnchors, hasLength(2));

      await tools();
      await tap(find.text(ar ? 'مثلث موجات إليوت' : 'Elliott triangle wave'));
      for (final (x, y) in [
        (.13, .87),
        (.22, .64),
        (.31, .82),
        (.40, .69),
        (.50, .78),
        (.60, .72)
      ]) {
        await fast(x, y);
      }
      final triangle = lines().last;
      expect(triangle.kind.name, 'elliottTriangle');
      expect(triangle.extraPathAnchors, hasLength(4));
      expect(lines(), hasLength(3));

      // Assert the actual overlay pixels, not just the model. Falling through
      // to the legacy line painter would add a misleading closing chord.
      final overlay = tester.widget<CustomPaint>(plot).painter!;
      final dynamic overlayLayout = (overlay as dynamic).layout;
      final dynamic impulseModel = overlayLayout.forDrawing(impulse);
      final impulsePoints = impulseModel.wave.points as List<Offset>;
      final centerLeg = Offset.lerp(impulsePoints[0], impulsePoints[1], .5)!;
      final centerChord =
          Offset.lerp(impulsePoints.first, impulsePoints.last, .49)!;
      final overlaySize = tester.getSize(plot);
      final width = overlaySize.width.ceil();
      final data = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        overlay.paint(ui.Canvas(recorder), overlaySize);
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, overlaySize.height.ceil());
        try {
          return (await image.toByteData())!;
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
      int alpha(Offset pos) =>
          data!.getUint8((pos.dy.floor() * width + pos.dx.floor()) * 4 + 3);
      expect(alpha(centerLeg), greaterThan(80));
      expect(alpha(centerChord), 0);
      ScaffoldMessenger.of(tester.element(pane)).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      await _capture(tester, figure, '$language-390-waves');

      Future<void> select(int index) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$index'));
      }

      await select(2);
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final dynamic model = layout.forDrawing(triangle)!;
      final points = model.wave.points as List<Offset>;
      final contact = tester.getTopLeft(plot) + points.last;
      final move = await tester.startGesture(contact);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(0, -8));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      expect(lines().last.extraPathAnchors.last,
          isNot(triangle.extraPathAnchors.last));
      expect(lines().last.extraPathAnchors.take(3),
          triangle.extraPathAnchors.take(3));
      expect(lines().first, same(impulse));
      expect(lines()[1], same(correction));
      await tap(undo);
      expect(lines().last, same(triangle));
      await select(2);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-pattern-labels'));
      await _capture(tester, figure, '$language-390-wave-options');
      await tap(key('drawing-appearance-apply'));
      expect(lines().last.patternLabelsVisible, isFalse);
      expect(lines().first.patternLabelsVisible, isTrue);
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
