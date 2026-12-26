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
  final output = Platform.environment['TRADELAB_CURVES_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_CURVES_FONT_DIR'];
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
        'Preview chart draws Curve and Double curve over synthetic candles (${ar ? 'ar' : 'en'})',
        (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final language = ar ? 'ar' : 'en';
      final locale = Locale(language);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      var marketLoads = 0;
      var accountOpens = 0;
      final figure = find.byKey(const Key('curve-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('curve-full-chart'),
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

      await _capture(tester, figure, '$language-320-candles');
      await tools();
      final choice = find.text(ar ? 'منحنى' : 'Curve');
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

      Finder hint(String arabic, String english) =>
          find.text(ar ? arabic : english);
      expect(hint('حدّد بداية المنحنى', 'Place curve start'), findsOneWidget);
      await fast(.12, .37);
      expect(hint('حدّد نهاية المنحنى', 'Place curve end'), findsOneWidget);
      await fast(.64, .34);
      expect(hint('حدّد نقطة الانحناء الأولى', 'Place first bend'),
          findsOneWidget);
      await fast(.36, .15);
      expect(lines().single.kind.name, 'curve');
      final simple = lines().single;
      expect(simple.channelAnchor, isNotNull);
      await tools();
      await tap(find.text(ar ? 'منحنى مزدوج' : 'Double curve'));
      await fast(.14, .72);
      await fast(.63, .80);
      await fast(.28, .51);
      expect(hint('حدّد نقطة الانحناء الثانية', 'Place second bend'),
          findsOneWidget);
      await fast(.50, .91);
      expect(lines().last.kind.name, 'doubleCurve');
      final original = lines().last;
      expect(lines(), hasLength(2));
      expect(original.fourthAnchor, isNotNull);

      Future<void> select(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      await select(1);
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final dynamic model = layout.forDrawing(original)!;
      final controls = model.curved.controls as List<Offset>;
      expect(controls, hasLength(4));
      final start = tester.getTopLeft(plot) + controls.last;
      final finger = await tester.startGesture(start);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, -12));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      final edited = lines().last;
      expect(edited.first, original.first);
      expect(edited.last, original.last);
      expect(edited.channelAnchor, original.channelAnchor);
      expect(edited.fourthAnchor, isNot(original.fourthAnchor));
      await tap(undo);
      expect(lines().last, same(original));
      await select(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-path-start'));
      await tap(key('drawing-appearance-path-end'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-pattern-dashed'));
      await _capture(tester, figure, '$language-320-curve-settings');
      await tap(key('drawing-appearance-apply'));
      expect(lines().last.pathArrows, 3);
      expect(lines().last.pattern, PineWitnessLinePattern.dashed);
      expect(lines().first, same(simple));
      final styled = lines().last;
      for (var i = 0; i < 2; i++) {
        final before = lines()[i];
        await select(i);
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        await tap(key(i == 0 ? 'drawing-coordinate-basis' : 'drawing-coordinate-fourth'));
        final n = i == 0 ? 2 : 3;
        const utc = 1700000000000 + 20 * 300000;
        for (final (field, value) in [
          ('drawing-coordinate-time-$n', PineDrawingMarketCoordinates.utcLabel(utc)),
          ('drawing-coordinate-price-$n', ar ? '١٠٩٫١٢٥' : '109.125'),
        ]) {
          await tester.enterText(key(field), value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }
        await _capture(tester, figure, '$language-320-exact-curve-$i');
        await tap(key('drawing-coordinate-apply'));
        final current = lines()[i];
        expect(current.first, before.first);
        expect(current.last, before.last);
        if (i == 1) expect(current.channelAnchor, before.channelAnchor);
        expect(i == 0 ? current.channelAnchor : current.fourthAnchor,
            (openUtcMs: utc, price: 109.125));
        expect(current.pathArrows, before.pathArrows);
        expect(current.pattern, before.pattern);
        final painted = (tester.widget<CustomPaint>(plot).painter as dynamic).layout
            as PineWitnessDrawingLayout;
        expect(painted.forDrawing(current)?.curved?.controls, hasLength(i == 0 ? 3 : 4));
        await tap(undo);
        expect(lines()[i], same(before));
      }
      expect(lines().last, same(styled));
      await _capture(tester, figure, '$language-320-curves');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
