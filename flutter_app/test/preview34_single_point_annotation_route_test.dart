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
  final output = Platform.environment['TRADELAB_POINT_MARKER_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_POINT_MARKER_FONT_DIR'];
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
        'Preview chart draws price labels and note pins over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('point-marker-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('point-marker-full-chart'),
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
      final priceLabel = find.text(ar ? 'ملصق السعر' : 'Price label');
      expect(priceLabel, findsOneWidget);
      await tap(priceLabel);
      await place(.22, .38);
      expect(lines().single.kind.name, 'priceLabel');
      final label = lines().single;
      expect(label.first, label.last);
      Future<void> select(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      await select(0);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('annotation-edit-text'));
      final exact =
          tester.widget<SelectableText>(key('annotation-exact-source-price'));
      expect(exact.data, label.first.price.toString());
      expect(key('annotation-text-field'), findsNothing);
      await tap(key('annotation-text-cancel'));

      await tools();
      await tap(find.text(ar ? 'دبوس ملاحظة' : 'Pin'));
      await place(.48, .56);
      final original = lines().last;
      expect(original.kind.name, 'pin');
      expect(original.first, original.last);
      await select(1);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('annotation-edit-text'));
      final memo = ar ? 'ملاحظة محلية مخفية' : 'Private chart marker';
      await tester.enterText(key('annotation-text-field'), memo);
      await tap(key('annotation-text-apply'));
      final withNote = lines().last;
      expect(withNote.note, memo);
      expect(withNote.first, original.first);
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final times =
          tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final raw = PineDrawingShelfCodec.encode(scope, lines(), times);
      final copy = PineDrawingShelfCodec.decode(scope, raw, times);
      expect(copy.last.first, copy.last.last);
      expect(copy.last.note, memo);
      await tools();
      await tap(key('drawing-open-objects'));
      await tester.enterText(key('drawing-object-search'), ar ? 'مَحَلِيَّة' : 'PRIVATE marker');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(key('drawing-object-select-0'), findsNothing);
      expect(key('drawing-object-select-1'), findsOneWidget);
      await tap(key('drawing-object-select-1'));

      for (var i = 0; i < 2; i++) {
        final before = lines()[i];
        await select(i);
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        expect(key('drawing-coordinate-last'), findsNothing);
        const utc = 1700000000000 + 20 * 300000;
        Future<void> enter(Finder field, String value) async {
          await tester.enterText(field, value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }
        await enter(key('drawing-coordinate-time-0'),
            PineDrawingMarketCoordinates.utcLabel(utc + 1));
        await tap(key('drawing-coordinate-apply'));
        expect(key('drawing-coordinate-time-0'), findsOneWidget);
        expect(lines()[i], same(before));
        await enter(key('drawing-coordinate-time-0'),
            PineDrawingMarketCoordinates.utcLabel(utc));
        await enter(key('drawing-coordinate-price-0'), ar ? '١٠٧٫١٢٥' : '107.125');
        await _capture(tester, figure, '$language-320-exact-anchor-$i');
        await tap(key('drawing-coordinate-apply'));
        final anchor = lines()[i];
        expect(anchor.first, (openUtcMs: utc, price: 107.125));
        expect(anchor.last, anchor.first);
        expect(anchor.note, before.note);
        expect(anchor.strokeWidth, before.strokeWidth);
        final edited = (tester.widget<CustomPaint>(plot).painter as dynamic).layout
            as PineWitnessDrawingLayout;
        expect(edited.forDrawing(anchor)?.annotation, isNotNull);
        await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
        expect(lines()[i], same(before));
      }

      final dynamic paint = tester.widget<CustomPaint>(plot).painter;
      final layout = paint.layout as PineWitnessDrawingLayout;
      final model = layout.forDrawing(withNote)!;
      final origin = tester.getTopLeft(plot);
      final semantics = tester.ensureSemantics();
      try {
        final show =
            find.semantics.byLabel(ar ? 'افتح ملاحظة الدبوس' : 'Open pin note');
        final hide =
            find.semantics.byLabel(ar ? 'أخفِ ملاحظة الدبوس' : 'Hide pin note');
        expect(find.semantics.byLabel(memo), findsNothing);
        expect(
            show
                .evaluate()
                .single
                .getSemanticsData()
                .hasAction(ui.SemanticsAction.tap),
            isTrue);
        await _capture(tester, figure, '$language-320-collapsed');
        await tester.tapAt(origin + model.first.translate(0, -7));
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
        expect(hide, findsOneWidget);
        expect(find.semantics.byLabel(memo), findsOneWidget);
        await _capture(tester, figure, '$language-320-expanded');
        await tester.tapAt(origin + model.first.translate(0, -7));
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
        expect(show, findsOneWidget);
        expect(find.semantics.byLabel(memo), findsNothing);
        final target = origin + model.first.translate(0, -7);
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 45));
        await tester.tapAt(target);
        await tester.pumpAndSettle();
        expect(key('annotation-text-field'), findsOneWidget);
        expect(
            tester
                .widget<TextField>(key('annotation-text-field'))
                .controller!
                .text,
            memo);
        await tap(key('annotation-text-cancel'));

        await select(1);
        final finger = await tester.startGesture(origin + model.first);
        for (var i = 0; i < 4; i++) {
          await finger.moveBy(const Offset(8, -10));
          await tester.pump();
        }
        await finger.up();
        await tester.pumpAndSettle();
        expect(lines().last.first, isNot(withNote.first));
        expect(lines().last.first, lines().last.last);
        expect(lines().last.note, memo);
        await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
        expect(lines().last, same(withNote));
        expect(find.semantics.byLabel(memo), findsNothing);
      } finally {
        semantics.dispose();
      }
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
