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
  final output = Platform.environment['TRADELAB_ANNOTATION_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ANNOTATION_FONT_DIR'];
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
        'Preview chart draws price notes and text callouts over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final priceNote = find.text(ar ? 'ملاحظة سعرية' : 'Price note');
      expect(priceNote, findsOneWidget);
      await tap(priceNote);
      Finder hint(String arabic, String english) =>
          find.text(ar ? arabic : english);
      expect(
          hint('حدّد نقطة الإشارة', 'Place annotation point'), findsOneWidget);
      await place(.15, .39);
      expect(hint('حدّد موضع النص', 'Place text box'), findsOneWidget);
      await place(.37, .24);
      expect(lines().single.kind.name, 'priceNote');
      final note = lines().single;
      Future<void> chooseObject(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      Future<void> editNote(String text) async {
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('annotation-edit-text'));
        final exact =
            tester.widget<SelectableText>(key('annotation-exact-source-price'));
        expect(exact.data, lines().first.first.price.toString());
        await _capture(tester, figure, '$language-390-exact-source');
        await tester.enterText(key('annotation-text-field'), text);
        await tap(key('annotation-text-apply'));
      }

      await chooseObject(0);
      await editNote(ar ? 'مرجع القمة' : 'Swing reference');
      expect(lines().first.note, ar ? 'مرجع القمة' : 'Swing reference');
      expect(lines().first.first, note.first);
      expect(lines().first.last, note.last);

      Future<void> startCallout() async {
        await tools();
        await tap(find.text(ar ? 'شرح بإشارة' : 'Callout'));
        await place(.33, .66);
        await place(.55, .48);
        expect(key('annotation-text-field'), findsOneWidget);
      }

      await startCallout();
      await tap(key('annotation-text-apply'));
      expect(key('annotation-text-field'), findsOneWidget);
      await tap(key('annotation-text-cancel'));
      expect(lines(), hasLength(1));
      await startCallout();
      await tester.enterText(key('annotation-text-field'),
          ar ? 'اختبار شمعة محلية' : 'Synthetic candle note');
      await tap(key('annotation-text-apply'));
      expect(lines(), hasLength(2));
      expect(lines().last.kind.name, 'callout');
      final original = lines().last;
      final currentNote = lines().first;
      await chooseObject(1);
      final dynamic paint = tester.widget<CustomPaint>(plot).painter;
      final layout = paint.layout as PineWitnessDrawingLayout;
      final p = layout.forDrawing(original)!;
      final finger =
          await tester.startGesture(tester.getTopLeft(plot) + p.last);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(8, -15));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(lines().last.first, original.first);
      expect(lines().last.last, isNot(original.last));
      expect(lines().last.note, original.note);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().last, same(original));
      expect(lines().first, same(currentNote));
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final times =
          tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      final raw = PineDrawingShelfCodec.encode(scope, lines(), times);
      final copy = PineDrawingShelfCodec.decode(scope, raw, times);
      expect(copy.last.note, original.note);
      expect(copy.first.first, currentNote.first);
      expect(copy.first.last, currentNote.last);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      for (var i = 0; i < 2; i++) {
        final before = lines()[i];
        final untouched = lines()[1 - i];
        await chooseObject(i);
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        await tap(key('drawing-coordinate-last'));
        Future<void> enter(String field, String value) async {
          await tester.enterText(key(field), value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }

        final utc = before.first.openUtcMs;
        await enter('drawing-coordinate-time-1',
            PineDrawingMarketCoordinates.utcLabel(utc + 1));
        await tap(key('drawing-coordinate-apply'));
        expect(key('drawing-coordinate-time-1'), findsOneWidget);
        expect(lines()[i], same(before));
        await enter('drawing-coordinate-time-1',
            PineDrawingMarketCoordinates.utcLabel(utc));
        final newPrice = before.first.price == 105.125 ? 106.125 : 105.125;
        await enter('drawing-coordinate-price-1', ar
            ? (newPrice == 105.125 ? '١٠٥٫١٢٥' : '١٠٦٫١٢٥')
            : newPrice.toString());
        await _capture(tester, figure, '$language-320-exact-leader-$i');
        await tap(key('drawing-coordinate-apply'));
        final changed = lines()[i];
        expect(changed.first, before.first);
        expect(changed.last, (openUtcMs: utc, price: newPrice));
        expect(changed.note, before.note);
        expect(lines()[1 - i], same(untouched));
        final geometry = (tester.widget<CustomPaint>(plot).painter as dynamic)
            .layout as PineWitnessDrawingLayout;
        expect(geometry.forDrawing(changed)?.annotation, isNotNull);
        final encoded = PineDrawingShelfCodec.encode(scope, lines(), times);
        final saved = PineDrawingShelfCodec.decode(scope, encoded, times)[i];
        expect((saved.first, saved.last, saved.note),
            (changed.first, changed.last, changed.note));
        await tap(undo);
        expect(lines()[i], same(before));
      }
      await _capture(tester, figure, '$language-320-annotations');
      final semantics = tester.ensureSemantics();
      try {
        await chooseObject(0);
        final exact = RegExp(RegExp.escape(currentNote.first.price.toString()));
        expect(find.semantics.byLabel(exact), findsOneWidget);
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
