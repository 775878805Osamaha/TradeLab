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
  final output = Platform.environment['TRADELAB_ADVANCED_CHANNEL_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_ADVANCED_CHANNEL_FONT_DIR'];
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
        'Preview chart draws three-anchor channels over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('advanced-channel-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('advanced-channel-full-chart'),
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
      final disjoint =
          find.text(ar ? 'قناة متوازية مزاحة' : 'Disjoint channel');
      expect(disjoint, findsOneWidget);
      await tap(disjoint);
      await place(.15, .27);
      await place(.46, .19);
      await place(.34, .40);
      expect(lines().single.kind.name, 'disjointChannel');
      final first = lines().single;
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-channel-midline'));
      await tap(key('drawing-appearance-channel-extend-right'));
      await tap(key('drawing-appearance-pattern-dashed'));
      await _capture(tester, figure, '$language-390-channel-settings');
      await tap(key('drawing-appearance-apply'));
      expect(lines().single.channelMidline, isFalse);
      expect(lines().single.channelExtendRight, isTrue);
      expect(lines().single.pattern, PineWitnessLinePattern.dashed);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(first));
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      final dynamic paint = tester.widget<CustomPaint>(plot).painter;
      final layout = paint.layout as PineWitnessDrawingLayout;
      final third = layout.forDrawing(first)!.control!;
      final origin = tester.getTopLeft(plot);
      final finger = await tester.startGesture(origin + third);
      await finger.moveBy(const Offset(15, 24));
      await tester.pump();
      await finger.moveBy(const Offset(10, 16));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      final dragged = lines().single;
      expect(dragged.first, first.first);
      expect(dragged.last, first.last);
      expect(dragged.channelAnchor!.price, isNot(first.channelAnchor!.price));
      expect(dragged.channelAnchor!.openUtcMs,
          isNot(first.channelAnchor!.openUtcMs));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(first));

      await tools();
      await tap(find.text(ar ? 'قناة بحدّ أفقي' : 'Flat top/bottom'));
      await place(.22, .82);
      await place(.68, .71);
      await place(.42, .58);
      expect(lines().last.kind.name, 'flatChannel');
      expect(lines(), hasLength(2));
      final originals=lines().toList();
      for (var i=0;i<2;i++) {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-exact-coordinates'));
        await tap(key('drawing-coordinate-basis'));
        const expectedOpen=1700000000000+20*300000;
        final exactTime=PineDrawingMarketCoordinates.utcLabel(expectedOpen);
        for (final (field,value) in [
          ('drawing-coordinate-time-2',exactTime),
          ('drawing-coordinate-price-2',ar ? '١١٢٫١٢٥' : '112.125'),
        ]) {
          await tester.enterText(key(field),value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }
        await _capture(tester, figure, '$language-320-channel-exact-$i');
        await tap(key('drawing-coordinate-apply'));
        final current=lines()[i];
        expect(current.first,originals[i].first);
        expect(current.last,originals[i].last);
        expect(current.channelAnchor,(openUtcMs:expectedOpen,price:112.125));
        expect(lines()[1-i],same(originals[1-i]));
        final editedLayout=(tester.widget<CustomPaint>(plot).painter as dynamic)
            .layout as PineWitnessDrawingLayout;
        expect(editedLayout.forDrawing(current)?.priceChannel, isNotNull);
        await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
        expect(lines()[i],same(originals[i]));
      }
      await _capture(tester, figure, '$language-320-channels');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
