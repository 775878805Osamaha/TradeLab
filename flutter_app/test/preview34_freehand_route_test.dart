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
  final output = Platform.environment['TRADELAB_FREEHAND_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_FREEHAND_FONT_DIR'];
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
        'Preview chart creates and edits sampled Brush and Highlighter strokes over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('freehand-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('freehand-full-chart'),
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
      final choice = find.text(ar ? 'فرشاة حرة' : 'Brush');
      expect(choice, findsOneWidget);
      await tap(choice);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      Offset at(double x, double y) {
        final bounds = tester.getRect(ruler);
        return bounds.topLeft + Offset(x * bounds.width, y * bounds.height);
      }

      // Cancelled pointer and two-finger contact never leave a partial shape.
      var finger = await tester.startGesture(at(.11, .30), pointer: 10);
      await finger.moveTo(at(.35, .35));
      await tester.pump();
      await finger.cancel();
      await tester.pumpAndSettle();
      expect(plot, findsNothing);
      finger = await tester.startGesture(at(.11, .30), pointer: 11);
      await finger.moveTo(at(.25, .30));
      final second = await tester.startGesture(at(.31, .35), pointer: 12);
      await second.up();
      await finger.up();
      await tester.pumpAndSettle();
      expect(plot, findsNothing);

      Future<void> stroke(List<Offset> samples) async {
        final gesture = await tester.startGesture(samples.first);
        for (final point in samples.skip(1)) {
          await gesture.moveTo(point);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await stroke([
        at(.13, .33),
        at(.18, .24),
        at(.29, .20),
        at(.40, .27),
        at(.50, .34),
        at(.60, .29)
      ]);
      final brush = lines().single;
      expect(brush.kind.name, 'brush');
      final brushSamples = (brush as dynamic).freehandSamples as List;
      expect(brushSamples, hasLength(6));
      expect((brushSamples[1] as dynamic).fraction, isNot(0));
      await tools();
      await tap(find.text(ar ? 'قلم تظليل' : 'Highlighter'));
      await stroke([
        at(.19, .57),
        at(.26, .62),
        at(.40, .67),
        at(.53, .59),
        at(.61, .54),
        at(.70, .57)
      ]);
      final marker = lines().last;
      expect(lines(), hasLength(2));
      expect(marker.kind.name, 'highlighter');
      await _capture(tester, figure, '$language-390-freehand');

      Future<void> openObjects() async {
        await tools();
        await tap(key('drawing-open-objects'));
      }

      await openObjects();
      await tap(key('drawing-object-select-1'));
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final dynamic model = layout.forDrawing(marker)!;
      final points = model.freehand.points as List<Offset>;
      final contact = tester.getTopLeft(plot) + points[2];
      final move = await tester.startGesture(contact);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(3, 9));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      expect(lines().last.first, isNot(marker.first));
      expect(lines().first, same(brush));
      await tap(undo);
      expect(lines().last, same(marker));
      await openObjects();
      await tap(key('drawing-object-delete-1'));
      await tap(key('drawing-object-confirm-delete'));
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      expect(lines().single, same(brush));
      await tap(undo);
      expect(lines().last, same(marker));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
