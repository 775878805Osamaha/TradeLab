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
  final output = Platform.environment['TRADELAB_POSITION_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_POSITION_FONT_DIR'];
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
        'Preview chart draws a position over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('position-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('position-full-chart'),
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

      await _capture(tester, figure, '$language-390-candles');
      await tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      final choice = find.text(ar ? 'رسم مركز بيع' : 'Long position drawing');
      expect(choice, findsOneWidget);
      await tap(choice);
      expect(find.text(ar ? 'حدّد سعر الدخول' : 'Place the entry'),
          findsOneWidget);
      await place(.28, .49);
      expect(
          find.text(ar ? 'حدّد سعر الوقف' : 'Place the stop'), findsOneWidget);
      await place(.49, ar ? .29 : .67);
      expect(find.text(ar ? 'حدّد سعر الهدف' : 'Place the target'),
          findsOneWidget);
      await place(.64, ar ? .78 : .21);

      final dynamic overlay = tester.widget<CustomPaint>(plot).painter;
      expect((overlay.lines as List).length, 1);
      expect((overlay.lines.first.kind as Enum).name,
          ar ? 'shortPosition' : 'longPosition');
      final before = overlay.lines.single as PineWitnessTrend;
      PineWitnessTrend position() =>
          (tester.widget<CustomPaint>(plot).painter as dynamic).lines.single
              as PineWitnessTrend;
      Finder key(String id) => find.byKey(ValueKey(id));
      final style = find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style');
      Future<void> select() async {
        await tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-0'));
      }
      await select();
      await tap(style);
      await tap(key('drawing-exact-coordinates'));
      await tap(key('drawing-coordinate-basis'));
      expect(find.text(ar ? 'نقطة الهدف' : 'Target point'), findsOneWidget);
      Future<void> enter(String field, String value) async {
        await tester.enterText(key(field), value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      await enter('drawing-coordinate-price-2', before.first.price.toString());
      await tap(key('drawing-coordinate-apply'));
      expect(key('drawing-coordinate-price-2'), findsOneWidget);
      expect(position(), same(before));
      final utc = before.first.openUtcMs;
      await enter('drawing-coordinate-time-2', PineDrawingMarketCoordinates.utcLabel(utc + 1));
      await enter('drawing-coordinate-price-2', before.channelAnchor!.price.toString());
      await tap(key('drawing-coordinate-apply'));
      expect(key('drawing-coordinate-time-2'), findsOneWidget);
      expect(position(), same(before));
      final price = before.channelAnchor!.price + (ar ? -.125 : .125);
      await enter('drawing-coordinate-time-2', PineDrawingMarketCoordinates.utcLabel(utc));
      await enter('drawing-coordinate-price-2', price.toString());
      await _capture(tester, figure, '$language-390-position-coordinates');
      await tap(key('drawing-coordinate-apply'));
      final changed = position();
      expect(changed.first, before.first);
      expect(changed.last, before.last);
      expect(changed.channelAnchor, (openUtcMs: utc, price: price));
      expect(changed.positionDistances!.target, price);
      final source=tester.widget<PineViewportGesturePane>(pane).revealedOpenUtcMs;
      const scope=(symbol:'BTCUSDT',timeframe:'5m');
      final restored=PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope,[changed],source),source).single;
      expect(restored.channelAnchor,changed.channelAnchor);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(position(),same(before));
      await select();
      await tap(style);
      await tap(find.text(ar ? 'قفل موضع الرسم' : 'Lock drawing position'));
      expect(position().positionLocked,isTrue);
      await tap(style);
      expect(tester.widget<PreviewRow>(key('drawing-exact-coordinates')).onTap,isNull);
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      await _capture(tester, figure, '$language-390-position');
      expect(tester.takeException(), isNull);
    });
  }
}
