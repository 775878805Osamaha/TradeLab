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
  final output = Platform.environment['TRADELAB_ELLIOTT_COMBOS_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ELLIOTT_COMBOS_FONT_DIR'];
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
        'Preview chart places, edits and converts manual Elliott combos over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('elliott-combos-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('elliott-combos-full-chart'),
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
          find.text(ar ? 'تركيب إليوت المزدوج' : 'Elliott double combo');
      expect(choice, findsOneWidget);
      await tap(choice);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      Future<void> fast(double x, double y) async {
        final box = tester.getRect(ruler);
        await tester.tapAt(box.topLeft + Offset(x * box.width, y * box.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      List<PineWitnessAnchor> draft() =>
          (tester.widget<CustomPaint>(plot).painter as dynamic).pendingPattern
              as List<PineWitnessAnchor>;
      const draftKey = 'drawing-wave-draft-coordinates';
      expect(key(draftKey), findsNothing);
      await fast(.13, .20);
      await fast(.26, .39);
      final firstDraft = draft().toList();
      await tap(key(draftKey));
      await tap(key('drawing-coordinate-pivot-1'));
      Future<void> field(String name, String value) async {
        await tester.enterText(key(name), value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      await field('drawing-coordinate-time-1',
          PineDrawingMarketCoordinates.utcLabel(firstDraft[0].openUtcMs));
      await tap(key('drawing-coordinate-apply'));
      expect(key('drawing-coordinate-time-1'), findsOneWidget);
      expect(draft(), orderedEquals(firstDraft));
      expect(lines(), isEmpty);
      await field('drawing-coordinate-time-1',
          PineDrawingMarketCoordinates.utcLabel(firstDraft[1].openUtcMs));
      await field('drawing-coordinate-price-1', ar ? '١٠٨٫١٢٥' : '108.125');
      await _capture(tester, figure, '$language-390-wave-draft');
      await tap(key('drawing-coordinate-apply'));
      final editedW=(openUtcMs:firstDraft[1].openUtcMs,price:108.125);
      expect(draft(), [firstDraft[0],editedW]);
      expect(lines(), isEmpty);
      await fast(.40, .26);
      await tap(undo);
      expect(draft(), [firstDraft[0],editedW]);
      for (final (x, y) in [(.40, .26), (.57, .43)]) {
        await fast(x, y);
      }
      final doubleCombo = lines().single;
      expect(doubleCombo.kind.name, 'elliottDoubleCombo');
      expect(doubleCombo.extraPathAnchors, hasLength(2));
      expect(doubleCombo.last, editedW);
      expect(key(draftKey), findsNothing);

      await tools();
      await tap(find.text(ar ? 'تركيب إليوت الثلاثي' : 'Elliott triple combo'));
      for (final (x, y) in [
        (.16, .55),
        (.25, .69),
        (.34, .59),
        (.43, .76),
        (.55, .68),
        (.67, .84)
      ]) {
        await fast(x, y);
      }
      final tripleCombo = lines().last;
      expect(tripleCombo.kind.name, 'elliottTripleCombo');
      expect(tripleCombo.extraPathAnchors, hasLength(4));

      Future<void> select(int index) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$index'));
      }

      Future<void> appearance() async {
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-open-appearance'));
      }

      final semantics = tester.ensureSemantics();
      try {
        await select(1);
        final x1 = find.semantics
            .byLabel(ar ? 'وصلة الموجة X، رقم 1' : 'Wave connector X 1');
        final x2 = find.semantics
            .byLabel(ar ? 'وصلة الموجة X، رقم 2' : 'Wave connector X 2');
        expect(x1.evaluate(), hasLength(1));
        expect(x2.evaluate(), hasLength(1));
      } finally {
        semantics.dispose();
      }
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final dynamic model = layout.forDrawing(tripleCombo)!;
      final points = model.wave.points as List<Offset>;
      final move =
          await tester.startGesture(tester.getTopLeft(plot) + points[4]);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(0, -9));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      final edited = lines().last;
      expect(
          edited.extraPathAnchors[2], isNot(tripleCombo.extraPathAnchors[2]));
      expect(edited.extraPathAnchors[3], tripleCombo.extraPathAnchors[3]);
      expect(edited.first, tripleCombo.first);
      await tap(undo);
      expect(lines().last, same(tripleCombo));

      await select(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-exact-coordinates'));
      await tap(key('drawing-coordinate-pivot-2'));
      expect(find.text(ar ? 'نقطة X1' : 'Point X1'), findsOneWidget);
      expect(find.text(ar ? 'نقطة X2' : 'Point X2'), findsOneWidget);
      final firstX = tripleCombo.extraPathAnchors[0];
      final secondX = tripleCombo.extraPathAnchors[2];
      final known = tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final lower = known.indexOf(tripleCombo.last.openUtcMs);
      final upper = known.indexOf(tripleCombo.extraPathAnchors[1].openUtcMs);
      expect(lower, greaterThanOrEqualTo(0));
      expect(upper - lower, greaterThan(2));
      final previous = key('drawing-coordinate-previous');
      final next = key('drawing-coordinate-next');
      final time = key('drawing-coordinate-time-2');
      String at(int i) => PineDrawingMarketCoordinates.utcLabel(known[i]);
      Future<void> prepareStep(int i) async {
        await tester.enterText(time, at(i));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await prepareStep(lower + 1);
      expect(tester.widget<PreviewAction>(previous).onPressed, isNull);
      await tap(next);
      expect(tester.widget<TextField>(time).controller!.text, at(lower + 2));
      await prepareStep(upper - 1);
      expect(tester.widget<PreviewAction>(next).onPressed, isNull);
      await tap(previous);
      expect(tester.widget<TextField>(time).controller!.text, at(upper - 2));
      expect(lines().last, same(tripleCombo));
      await tester.enterText(key('drawing-coordinate-time-2'),
          PineDrawingMarketCoordinates.utcLabel(tripleCombo.last.openUtcMs));
      await tester.pump();
      await tap(key('drawing-coordinate-apply'));
      expect(lines().last, same(tripleCombo));
      expect(key('drawing-coordinate-time-2'), findsOneWidget);
      await tester.enterText(key('drawing-coordinate-time-2'),
          PineDrawingMarketCoordinates.utcLabel(firstX.openUtcMs));
      await tester.enterText(key('drawing-coordinate-price-2'), ar ? '١٠٤٫١٢٥' : '104.125');
      await tester.pump();
      await tap(key('drawing-coordinate-pivot-4'));
      await tester.enterText(key('drawing-coordinate-price-4'), ar ? '١٠٦٫٢٥' : '106.25');
      await tester.pump();
      await _capture(tester, figure, '$language-390-wave-exact-coordinates');
      await tap(key('drawing-coordinate-apply'));
      final numericallyEdited = lines().last;
      expect(numericallyEdited.extraPathAnchors[0], (openUtcMs: firstX.openUtcMs, price: 104.125));
      expect(numericallyEdited.extraPathAnchors[2], (openUtcMs: secondX.openUtcMs, price: 106.25));
      expect(numericallyEdited.extraPathAnchors[1], tripleCombo.extraPathAnchors[1]);
      expect(numericallyEdited.extraPathAnchors[3], tripleCombo.extraPathAnchors[3]);
      expect(numericallyEdited.first, tripleCombo.first);
      expect(numericallyEdited.last, tripleCombo.last);
      expect(numericallyEdited.palette, tripleCombo.palette);
      await tap(undo);
      expect(lines().last, same(tripleCombo));

      await select(1);
      await appearance();
      await tap(key('drawing-appearance-wave-connectors'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-apply'));
      expect((lines().last as dynamic).waveConnectorAccent, isTrue);
      final decorated = lines().last;
      await _capture(tester, figure, '$language-390-combos');

      await select(1);
      await appearance();
      expect(
          key('drawing-appearance-wave-form-elliottCorrection'), findsNothing);
      await tap(key('drawing-appearance-wave-form-elliottImpulse'));
      await _capture(tester, figure, '$language-390-wave-form');
      await tap(key('drawing-appearance-apply'));
      final converted = lines().last;
      expect(converted.kind.name, 'elliottImpulse');
      expect(converted.first, tripleCombo.first);
      expect(converted.last, tripleCombo.last);
      expect(converted.extraPathAnchors, tripleCombo.extraPathAnchors);
      expect(converted.palette, decorated.palette);
      expect((converted as dynamic).waveConnectorAccent, isFalse);
      expect(lines().first, same(doubleCombo));
      await _capture(tester, figure, '$language-390-converted');
      await tap(undo);
      expect(lines().last, same(decorated));
      expect(lines().first, same(doubleCombo));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
