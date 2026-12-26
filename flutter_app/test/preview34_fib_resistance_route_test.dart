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
  final output = Platform.environment['TRADELAB_FIB_RESISTANCE_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_FIB_RESISTANCE_FONT_DIR'];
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
        'Preview chart draws and edits displayed Fibonacci fan and arcs over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('fib-resistance-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('fib-resistance-full-chart'),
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
      final choice =
          find.text(ar ? 'مروحة مقاومة فيبوناتشي' : 'Fib speed resistance fan');
      expect(choice, findsOneWidget);
      await tap(choice);
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      Future<void> fast(double x, double y) async {
        final box = tester.getRect(ruler);
        await tester.tapAt(box.topLeft + Offset(x * box.width, y * box.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      await fast(.11, .41);
      await fast(.57, .19);
      final fan = lines().single;
      expect(fan.kind.name, 'fibSpeedFan');
      await tools();
      await tap(find
          .text(ar ? 'أقواس مقاومة فيبوناتشي' : 'Fib speed resistance arcs'));
      await fast(.28, .70);
      await fast(.61, .56);
      final arcs = lines().last;
      expect(arcs.kind.name, 'fibSpeedArcs');

      Future<void> select(int i) async {
        await tools();
        await tap(key('drawing-open-objects'));
        await tap(key('drawing-object-select-$i'));
      }

      Future<void> settings() async {
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await tap(key('drawing-fib-resistance-settings'));
      }

      await select(0);
      await settings();
      await tester.enterText(
          key('resistance-price-levels'), ar ? '٠٫٣٨٢، ٠٫٦١٨' : '0.382, 0.618');
      await tester.enterText(key('resistance-time-levels'), '0.5, 0.8');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(key('resistance-reverse'));
      await tap(key('resistance-apply'));
      final styled = lines().first;
      final dynamic options = (styled as dynamic).resistance;
      expect(options.levels, [.382, .618]);
      expect(options.timeLevels, [.5, .8]);
      expect(options.reverse, isTrue);
      expect(styled.first, fan.first);
      expect(styled.last, fan.last);
      await tap(undo);
      expect(lines().first, same(fan));

      await select(1);
      final dynamic painter = tester.widget<CustomPaint>(plot).painter;
      final layout = painter.layout as PineWitnessDrawingLayout;
      final projected = layout.forDrawing(arcs)!;
      final handle = tester.getTopLeft(plot) + projected.last;
      final move = await tester.startGesture(handle);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(0, 9));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      expect(lines().last.first, arcs.first);
      expect(lines().last.last, isNot(arcs.last));
      await tap(undo);
      expect(lines().last, same(arcs));
      await select(1);
      await settings();
      await tester.enterText(key('resistance-price-levels'), '0.382, 0.618');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(key('resistance-full-circle'));
      await _capture(tester, figure, '$language-390-level-settings');
      await tap(key('resistance-apply'));
      final dynamic circleOptions = (lines().last as dynamic).resistance;
      expect(circleOptions.fullCircle, isTrue);
      expect(lines().last.first, arcs.first);
      expect(lines().last.last, arcs.last);
      expect(lines().first, same(fan));
      await _capture(tester, figure, '$language-390-fan-and-arcs');
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
