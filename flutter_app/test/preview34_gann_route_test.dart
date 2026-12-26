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
  final output = Platform.environment['TRADELAB_GANN_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_GANN_FONT_DIR'];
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
        'Preview chart draws Gann box and fan over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('gann-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('gann-full-chart'),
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
      final box = find.text(ar ? 'صندوق غان' : 'Gann box');
      expect(box, findsOneWidget);
      await tap(box);
      await place(.13, .42);
      await place(.44, .16);
      expect(lines().single.kind.name, 'gannBox');
      final original = lines().single;
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-gann-diagonals'));
      await _capture(tester, figure, '$language-390-gann-settings');
      await tap(key('drawing-appearance-apply'));
      expect((lines().single as dynamic).gannMask,
          isNot((original as dynamic).gannMask));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(original));
      Future<void> openGannAppearance() async {
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-open-appearance'));
      }
      dynamic drawingPainter() => tester.widget<CustomPaint>(plot).painter;
      Future<void> plotTap(Offset local) async {
        await tester.tapAt(tester.getTopLeft(plot) + local);
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
      }
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      await openGannAppearance();
      await tap(key('drawing-appearance-gann-price'));
      await tap(key('drawing-appearance-gann-time'));
      await tap(key('drawing-appearance-apply'));
      final filled = lines().single;
      expect(filled.gannMask & 3, 0);
      expect(filled.fillEnabled, isTrue);
      final hitLayout = drawingPainter().layout as PineWitnessDrawingLayout;
      final boxProjection = hitLayout.forDrawing(filled)!;
      final bounds = Rect.fromPoints(boxProjection.first, boxProjection.last);
      expect(bounds.width, greaterThan(24));
      expect(bounds.height, greaterThan(24));
      final plotSize = tester.getSize(plot);
      // Stay left of the box and away from the right-side price ruler.
      final empty = Offset(plotSize.width * .04, plotSize.height * .72);
      expect(bounds.inflate(12).contains(empty), isFalse);
      await plotTap(empty);
      expect(drawingPainter().selected, isNull);
      await plotTap(bounds.center);
      expect(drawingPainter().selected, 0);
      await _capture(tester, figure, '$language-390-gann-fill-selected');
      await openGannAppearance();
      await tap(key('drawing-appearance-fill-none'));
      await tap(key('drawing-appearance-apply'));
      expect(lines().single.fillEnabled, isFalse);
      await plotTap(empty);
      expect(drawingPainter().selected, isNull);
      await plotTap(bounds.center);
      expect(drawingPainter().selected, isNull);
      await _capture(tester, figure, '$language-390-gann-outline-not-selected');
      final drawingUndo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      await tap(drawingUndo);
      expect(lines().single, same(filled));
      await tap(drawingUndo);
      expect(lines().single, same(original));

      await tools();
      await tap(find.text(ar ? 'مروحة غان' : 'Gann fan'));
      await place(.22, .72);
      await place(.47, .56);
      expect(lines().last.kind.name, 'gannFan');
      expect(lines(), hasLength(2));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-gann-angle-7'));
      await tap(key('drawing-appearance-apply'));
      expect(lines().last.palette, 2);
      expect(((lines().last as dynamic).gannMask as int) & (1 << 7), 0);
      await _capture(tester, figure, '$language-390-gann');
      final styledFan = lines().last;

      Future<void> coordinates(int index) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$index'));
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        await tap(key('drawing-coordinate-last'));
      }

      await coordinates(1);
      await tester.enterText(key('drawing-coordinate-price-1'),
          styledFan.first.price.toString());
      await tester.pump();
      await tap(key('drawing-coordinate-apply'));
      expect(lines().last, same(styledFan)); // zero calibration rejected
      expect(key('drawing-coordinate-price-1'), findsOneWidget);
      await tester.enterText(key('drawing-coordinate-price-1'),
          ar ? '١٠٥٫١٢٥' : '105.125');
      await tester.pump();
      await _capture(tester, figure, '$language-390-gann-exact');
      await tap(key('drawing-coordinate-apply'));
      expect(lines().last.last.price, 105.125);
      expect(lines().last.last.openUtcMs, styledFan.last.openUtcMs);
      expect(lines().last.first, styledFan.first);
      expect(lines().last.gannMask, styledFan.gannMask);
      expect(lines().last.palette, styledFan.palette);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().last, same(styledFan));

      await tools();
      await tap(find.text(ar ? 'تصحيح فيبوناتشي' : 'Fibonacci retracement'));
      await place(.28, .25);
      await place(.62, .38);
      final retracement = lines().last;
      expect(retracement.kind, PineWitnessDrawingKind.fibonacci);
      await coordinates(2);
      await tester.enterText(
          key('drawing-coordinate-price-1'), ar ? '١٠٨٫٢٥' : '108.25');
      await tester.pump();
      await tap(key('drawing-coordinate-apply'));
      expect(lines().last.last.price, 108.25);
      expect(lines().last.first, retracement.first);
      expect(lines().last.last.openUtcMs, retracement.last.openUtcMs);
      final beforeReverse = lines().last;
      final fan = lines()[1];
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-2'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-fib-reverse'));
      await _capture(tester, figure, '$language-390-retracement-reverse');
      await tap(key('drawing-appearance-apply'));
      final reversed = lines().last;
      expect(reversed.fibReverse, isTrue);
      expect(reversed.first, beforeReverse.first);
      expect(reversed.last, beforeReverse.last);
      expect(lines()[1], same(fan));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().last, same(beforeReverse));
      await tap(find.byTooltip(ar ? 'إعادة تغيير الرسم' : 'Redo drawing change'));
      expect(lines().last, same(reversed));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
