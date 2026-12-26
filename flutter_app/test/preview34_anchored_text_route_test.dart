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
  final output = Platform.environment['TRADELAB_ANCHORED_TEXT_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ANCHORED_TEXT_FONT_DIR'];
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
        'Preview chart keeps Anchored text fixed while market text moves over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('anchored-text-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('anchored-text-full-chart'),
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
      final choice = find.text(ar ? 'نص ثابت على الشاشة' : 'Anchored text');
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

      Future<void> enter(String note) async {
        await tester.pumpAndSettle();
        await tester.enterText(key('annotation-text-field'), note);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tap(key('annotation-text-apply'));
      }

      await fast(.57, .25);
      await tester.pumpAndSettle();
      await tap(key('annotation-text-cancel'));
      expect(plot, findsNothing);
      await tools();
      await tap(choice);
      await fast(.57, .25);
      await enter(ar ? 'ملاحظة ثابتة على الشاشة' : 'Fixed on screen');

      await tools();
      await tap(find.text(ar ? 'نص على الشارت' : 'Chart text'));
      await fast(.36, .52);
      await enter(ar ? 'نص يتبع الشمعة' : 'Moves with the candle');
      final anchored = lines().first;
      final chart = lines().last;
      expect(anchored.kind.name, 'anchoredText');
      expect(chart.kind.name, 'chartText');
      PineWitnessDrawingProjection model(PineWitnessTrend line) =>
          ((tester.widget<CustomPaint>(plot).painter as dynamic).layout
                  as PineWitnessDrawingLayout)
              .forDrawing(line)!;
      final fixed = model(anchored).first;
      final raw = model(chart).first;
      await _capture(tester, figure, '$language-390-before-touch');

      final center = tester.getTopLeft(plot) +
          Offset(tester.getSize(plot).width * .45,
              tester.getSize(plot).height * .74);
      final finger = await tester.startGesture(center);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(13, 0));
        await tester.pump(const Duration(milliseconds: 90));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(model(anchored).first, fixed);
      expect(model(chart).first.dx, isNot(raw.dx));
      double spacing() => (tester.widget<CustomPaint>(plot).painter as dynamic)
          .viewport
          .barWidth as double;
      final pannedSpacing = spacing();
      final left =
          await tester.startGesture(center.translate(-24, 0), pointer: 21);
      final right =
          await tester.startGesture(center.translate(24, 0), pointer: 22);
      for (var i = 0; i < 5; i++) {
        await left.moveBy(const Offset(-6, 0));
        await right.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 45));
      }
      await right.up();
      await left.up();
      await tester.pumpAndSettle();
      expect(model(anchored).first, fixed);
      expect(spacing(), greaterThan(pannedSpacing));
      await _capture(tester, figure, '$language-390-after-touch');

      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      final move = await tester.startGesture(tester.getTopLeft(plot) + fixed);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(-8, 9));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      expect(model(lines().first).first, isNot(fixed));
      await tap(undo);
      expect(model(lines().first).first, fixed);
      expect(lines().first, same(anchored));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('annotation-edit-text'));
      await enter(ar ? 'ملاحظة ثابتة معدّلة' : 'Edited fixed note');
      expect(lines().first.note, isNot(anchored.note));
      expect(model(lines().first).first, fixed);
      expect(lines().last, same(chart));
      await _capture(tester, figure, '$language-390-edited');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
