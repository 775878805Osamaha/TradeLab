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
  final output = Platform.environment['TRADELAB_CHAIN_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_CHAIN_FONT_DIR'];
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
        'Preview chart draws Path and Polyline over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('chain-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('chain-full-chart'),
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
      final path = find.text(ar ? 'مسار بأسهم' : 'Path');
      expect(path, findsOneWidget);
      await tap(path);
      final finish = key('drawing-chain-finish');
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      await place(.11, .39);
      await place(.22, .18);
      await place(.37, .29);
      await tap(undo);
      await place(.38, .31);
      await place(.48, .21);
      await place(.64, .33);
      await tap(finish);
      expect(lines().single.kind.name, 'path');
      final first = lines().single;
      expect(((first as dynamic).extraPathAnchors as List), hasLength(3));
      Future<void> select(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      await select(0);
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final dynamic projection = layout.forDrawing(first)!;
      final vertices = projection.chain.vertices as List<Offset>;
      final finger =
          await tester.startGesture(tester.getTopLeft(plot) + vertices[3]);
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, -12));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      final moved = lines().first;
      expect(moved.first, first.first);
      expect(moved.last, first.last);
      expect((moved as dynamic).extraPathAnchors[1],
          isNot((first as dynamic).extraPathAnchors[1]));
      expect((moved as dynamic).extraPathAnchors[0],
          (first as dynamic).extraPathAnchors[0]);
      await tap(undo);
      expect(lines().single, same(first));
      await select(0);
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-path-start'));
      await tap(key('drawing-appearance-color-2'));
      await tap(key('drawing-appearance-apply'));
      expect((lines().single as dynamic).pathArrows, 3);

      await tools();
      await tap(find.text(ar ? 'خط متعدد النقاط' : 'Polyline'));
      await place(.14, .62);
      await place(.37, .50);
      await place(.62, .64);
      await place(.57, .79);
      await place(.30, .84);
      await _capture(tester, figure, '$language-390-close-controls');
      if (ar) {
        // Returning to the displayed first vertex closes without a sixth point.
        final pending = tester.widget<CustomPaint>(plot).painter as dynamic;
        final a = pending.pending as PineWitnessAnchor;
        final point = PineWitnessTrend.project(a, pending.times as List<int>,
            pending.viewport, pending.scale, pending.plot)!;
        await tester.tapAt(tester.getTopLeft(plot) + point);
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
      } else {
        await tap(key('drawing-chain-close'));
      }
      expect(lines().last.kind.name, 'polyline');
      expect((lines().last as dynamic).polyClosed, isTrue);
      expect(
          ((lines().last as dynamic).extraPathAnchors as List), hasLength(3));
      await _capture(tester, figure, '$language-390-chains');

      await tools();
      await tap(find.text(ar ? 'خط متعدد النقاط' : 'Polyline'));
      await place(.20, .46);
      await place(.36, .40);
      final bounds =
          tester.getRect(find.byKey(const ValueKey('pine-witness-rulers')));
      final end =
          bounds.topLeft + Offset(bounds.width * .63, bounds.height * .43);
      await tester.tapAt(end);
      await tester.pump(const Duration(milliseconds: 45));
      await tester.tapAt(end);
      await tester.pumpAndSettle();
      expect(lines(), hasLength(3));
      expect((lines().last as dynamic).polyClosed, isFalse);
      expect(
          ((lines().last as dynamic).extraPathAnchors as List), hasLength(1));
      await tap(undo);
      expect(lines(), hasLength(2));
      final style = find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style');
      for (var i=0;i<2;i++) {
        final before = lines()[i];
        final points = PinePolylineGeometry.anchors(before);
        await select(i);
        await tap(style);
        await tap(key('drawing-exact-coordinates'));
        await tap(key('drawing-coordinate-chain-vertex'));
        await tap(find.text(ar ? 'النقطة 3' : 'Point 3'));
        Future<void> exact(String id,String value) async {
          await tester.enterText(key(id),value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }
        final time = points[1].openUtcMs;
        await exact('drawing-coordinate-time-2',PineDrawingMarketCoordinates.utcLabel(time));
        await exact('drawing-coordinate-price-2',points[1].price.toString());
        await tap(key('drawing-coordinate-apply'));
        expect(key('drawing-coordinate-price-2'),findsOneWidget);
        expect(lines()[i],same(before));
        final price=points[1].price+2;
        await exact('drawing-coordinate-price-2',price.toString());
        await _capture(tester,figure,'$language-390-exact-chain-$i');
        await tap(key('drawing-coordinate-apply'));
        final changed=lines()[i];
        expect(PinePolylineGeometry.anchors(changed),orderedEquals(
            [...points]..[2]=(openUtcMs:time,price:price)));
        expect(changed.pathArrows,before.pathArrows);
        expect(changed.polyClosed,before.polyClosed);
        await tap(undo);
        expect(lines()[i],same(before));
      }
      for (var i=0;i<2;i++) {
        final before = lines()[i];
        final other = lines()[1-i];
        final points = PinePolylineGeometry.anchors(before);
        await select(i);
        await tap(style);
        await tap(key('drawing-remove-chain-point'));
        final apply = key('drawing-remove-chain-apply');
        expect(tester.widget<PreviewAction>(apply).onPressed,isNull);
        expect(key('drawing-remove-chain-choice-0'),findsNothing);
        expect(key('drawing-remove-chain-choice-' + (points.length-1).toString()),findsNothing);
        await tap(key('drawing-remove-chain-choice-2'));
        expect(lines()[i],same(before));
        await _capture(tester,figure,'$language-390-remove-vertex-$i');
        await tap(apply);
        final updated=lines()[i];
        expect(PinePolylineGeometry.anchors(updated),
            orderedEquals([...points]..removeAt(2)));
        expect(updated.pathArrows,before.pathArrows);
        expect(updated.polyClosed,before.polyClosed);
        expect(lines()[1-i],same(other));
        const scope=(symbol:'BTCUSDT',timeframe:'5m');
        final source=tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
        final restored=PineDrawingShelfCodec.decode(scope,
            PineDrawingShelfCodec.encode(scope,[updated],source),source).single;
        expect(PinePolylineGeometry.anchors(restored),
            orderedEquals(PinePolylineGeometry.anchors(updated)));
        await tap(undo);
        expect(lines()[i],same(before));
      }
      for (var i = 0; i < 2; i++) {
        final before = lines()[i];
        final other = lines()[1-i];
        await select(i);
        await tap(style);
        await tap(key('drawing-reverse-chain'));
        final updated = lines()[i];
        expect(PinePolylineGeometry.anchors(updated),
            orderedEquals(PinePolylineGeometry.anchors(before).reversed));
        expect(updated.pathArrows, before.pathArrows);
        expect(updated.polyClosed, before.polyClosed);
        expect(lines()[1-i], same(other));
        await tap(undo);
        expect(lines()[i], same(before));
      }
      await select(0);
      await tap(style);
      await tap(find.text(ar?'قفل موضع الرسم':'Lock drawing position'));
      await tap(style);
      expect(tester.widget<PreviewRow>(key('drawing-remove-chain-point')).onTap,isNull);
      expect(tester.widget<PreviewRow>(key('drawing-reverse-chain')).onTap, isNull);
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
