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
  final output = Platform.environment['TRADELAB_HARMONIC_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_HARMONIC_FONT_DIR'];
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
        'Preview chart draws manual harmonic patterns over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('harmonic-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('harmonic-full-chart'),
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

      await _capture(tester, figure, '$language-320-candles');
      await tools();
      final abcd = find.text(ar ? 'نموذج ABCD' : 'ABCD pattern');
      expect(abcd, findsOneWidget);
      await tap(abcd);
      Finder hint(String point) =>
          find.text(ar ? 'حدّد النقطة $point' : 'Place point $point');
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      expect(hint('A'), findsOneWidget);
      await place(.15, .15);
      await place(.29, .34);
      expect(hint('C'), findsOneWidget);
      await place(.29, .19); // Duplicate timestamp cannot consume a point.
      expect(hint('C'), findsOneWidget);
      await place(.43, .20);
      expect(hint('D'), findsOneWidget);
      await tap(undo);
      expect(hint('C'), findsOneWidget);
      await place(.45, .19);
      await place(.65, .38);
      expect(lines().single.kind.name, 'abcd');
      final first = lines().single;
      expect((first as dynamic).fourthAnchor, isNotNull);
      await tools();
      await tap(find.text(ar ? 'نموذج سايفر' : 'XABCD pattern'));
      expect(hint('X'), findsOneWidget);
      await place(.16, .77);
      await place(.28, .60);
      await place(.39, .68);
      await place(.54, .56);
      await place(.69, .725);
      expect(lines().last.kind.name, ar ? 'cypher' : 'xabcd');
      expect(lines(), hasLength(2));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      final original = lines().last;
      final dynamic paint = tester.widget<CustomPaint>(plot).painter;
      final layout = paint.layout as PineWitnessDrawingLayout;
      final dynamic geometry = layout.forDrawing(original)!;
      final points = geometry.harmonic.points as List<Offset>;
      expect(points, hasLength(5));
      final finger =
          await tester.startGesture(tester.getTopLeft(plot) + points.last);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, 17));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      final dynamic changed = lines().last;
      expect(changed.first, original.first);
      expect(changed.last, original.last);
      expect(changed.channelAnchor, original.channelAnchor);
      expect(changed.fourthAnchor, (original as dynamic).fourthAnchor);
      expect(changed.fifthAnchor, isNot((original as dynamic).fifthAnchor));
      await tap(undo);
      expect(lines().last, same(original));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-pattern-ratios'));
      await _capture(tester, figure, '$language-320-pattern-settings');
      await tap(key('drawing-appearance-apply'));
      expect((lines().last as dynamic).patternRatiosVisible, isFalse);
      await tap(undo);
      expect(lines().last, same(original));
      for (var i = 0; i < 2; i++) {
        final before = lines()[i];
        final anchors = PineHarmonicGeometry.anchors(before);
        final n = anchors.length - 1;
        final old = anchors.last;
        final previous = anchors[n - 1];
        final price = old.price + (old.price > previous.price ? 0.125 : -0.125);
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        await tap(key('drawing-coordinate-pivot-$n'));
        Future<void> enter(Finder field, String text) async {
          await tester.enterText(field, text);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }
        await enter(key('drawing-coordinate-time-$n'),
            PineDrawingMarketCoordinates.utcLabel(previous.openUtcMs));
        await tap(key('drawing-coordinate-apply'));
        expect(key('drawing-coordinate-time-$n'), findsOneWidget);
        expect(lines()[i], same(before));
        await enter(key('drawing-coordinate-time-$n'),
            PineDrawingMarketCoordinates.utcLabel(old.openUtcMs));
        await enter(key('drawing-coordinate-price-$n'), price.toString());
        await _capture(tester, figure, '$language-320-pattern-exact-$i');
        await tap(key('drawing-coordinate-apply'));
        final updated = lines()[i];
        expect(PineHarmonicGeometry.anchors(updated), orderedEquals([
          ...anchors.take(n), (openUtcMs: old.openUtcMs, price: price),
        ]));
        final rendered = (tester.widget<CustomPaint>(plot).painter as dynamic).layout
            as PineWitnessDrawingLayout;
        expect(rendered.forDrawing(updated)?.harmonic?.labels, before.kind.patternLabels);
        expect(updated.patternRatiosVisible, before.patternRatiosVisible);
        await tap(undo);
        expect(lines()[i], same(before));
      }
      await _capture(tester, figure, '$language-320-patterns');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
