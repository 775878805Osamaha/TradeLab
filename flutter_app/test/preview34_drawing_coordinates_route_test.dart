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

int _open(int i) => 1700000000000 + (i + (i >= 14 ? 2 : 0)) * 300000;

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
            _open(i),
            _open(i) + 300000,
          ),
      ],
      const [],
      null,
    );

Future<void> _capture(WidgetTester tester, Finder boundary, String name) async {
  final output =
      Platform.environment['TRADELAB_DRAWING_COORDINATES_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_DRAWING_COORDINATES_FONT_DIR'];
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
        'Preview chart edits exact trend and range candle coordinates over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('drawing-coordinates-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('drawing-coordinates-full-chart'),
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

      expect(key('drawing-objects-direct'), findsNothing);
      await _capture(tester, figure, '$language-390-candles');
      await tap(find.byTooltip(ar ? 'خط الاتجاه' : 'Trend line'));
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      Future<void> fast(double x, double y) async {
        final box = tester.getRect(ruler);
        await tester.tapAt(box.topLeft + Offset(x * box.width, y * box.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      await fast(.17, .42);
      await fast(.55, .28);
      final trend = lines().single;
      expect(trend.kind.name, 'trend');
      await tools();
      await tap(find.text(ar ? 'نطاق الوقت' : 'Time range'));
      await fast(.19, .62);
      await fast(.65, .73);
      final range = lines().last;
      expect(range.kind.name, 'timeRange');

      final style = find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style');
      Future<void> select(int i) async {
        if (i == 0) {
          final shortcut = key('drawing-objects-direct');
          expect(tester.getSize(shortcut).width, greaterThanOrEqualTo(44));
          await tap(shortcut);
          await _capture(tester, figure, '$language-390-drawings-direct');
        } else {
          await tools();
          await tap(key('drawing-open-objects'));
        }
        await tap(key('drawing-object-select-$i'));
      }

      Future<void> editor() async {
        await tap(style);
        await tap(key('drawing-exact-coordinates'));
      }

      Future<void> enter(Finder field, String value) async {
        await tester.enterText(field, value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      String at(int i) => PineDrawingMarketCoordinates.utcLabel(_open(i));

      await select(0);
      await editor();
      await enter(key('drawing-coordinate-price-0'), '101.25');
      await tap(key('drawing-coordinate-cancel'));
      expect(lines().first, same(trend));

      await editor();
      final missing = PineDrawingMarketCoordinates.utcLabel(_open(13) + 300000);
      await enter(key('drawing-coordinate-time-0'), missing);
      await tap(key('drawing-coordinate-apply'));
      expect(key('drawing-coordinate-time-0'), findsOneWidget);
      expect(lines().first, same(trend));
      await enter(key('drawing-coordinate-time-0'), at(13));
      expect(find.text(ar ? 'إزاحة الكل شمعة للأمام'
          : 'Shift all one candle forward'), findsOneWidget);
      await tap(key('drawing-coordinate-shift-all-1'));
      expect(
          tester.widget<TextField>(key('drawing-coordinate-time-0'))
              .controller!.text, at(14));
      await tap(key('drawing-coordinate-last'));
      expect(
          tester.widget<TextField>(key('drawing-coordinate-time-1'))
              .controller!.text,
          PineDrawingMarketCoordinates.utcLabel(
              _open(List.generate(36, _open).indexOf(trend.last.openUtcMs) + 1)));
      await tap(key('drawing-coordinate-first'));
      await tap(key('drawing-coordinate-shift-all--1'));

      await tap(key('drawing-coordinate-next'));
      expect(
          tester
              .widget<TextField>(key('drawing-coordinate-time-0'))
              .controller!
              .text,
          at(14));
      await enter(
          key('drawing-coordinate-price-0'), ar ? '١٠٥٫١٢٥' : '105.125');
      await tap(key('drawing-coordinate-last'));
      await enter(key('drawing-coordinate-time-1'), at(25));
      await enter(key('drawing-coordinate-price-1'), '111.875');
      await _capture(tester, figure, '$language-390-coordinate-editor');
      await tap(key('drawing-coordinate-apply'));
      final changed = lines().first;
      expect(changed.first, (openUtcMs: _open(14), price: 105.125));
      expect(changed.last, (openUtcMs: _open(25), price: 111.875));
      expect(lines().last, same(range));
      await _capture(tester, figure, '$language-390-exact-coordinates');
      await tap(undo);
      expect(lines().first, same(trend));
      expect(lines().last, same(range));

      // Undo deliberately clears selection. Reopen this exact drawing before
      // exercising a second edit and verifying it consumes one Undo step.
      expect(style, findsNothing);
      await select(0);
      // A group shift is staged, applied once, and undone as one drawing edit.
      await editor();
      await tap(key('drawing-coordinate-shift-all-1'));
      await tap(key('drawing-coordinate-apply'));
      final shifted = lines().first;
      final witnessed = List.generate(36, _open);
      expect(shifted.first.openUtcMs,
          witnessed[witnessed.indexOf(trend.first.openUtcMs) + 1]);
      expect(shifted.last.openUtcMs,
          witnessed[witnessed.indexOf(trend.last.openUtcMs) + 1]);
      expect(shifted.first.price, trend.first.price);
      expect(shifted.last.price, trend.last.price);
      expect(lines().last, same(range));
      await tap(undo);
      expect(lines().first, same(trend));

      await select(1);
      await editor();
      await tap(key('drawing-coordinate-last'));
      await enter(key('drawing-coordinate-time-1'), at(28));
      await tap(key('drawing-coordinate-apply'));
      final adjusted = lines().last;
      expect(adjusted.first, range.first);
      expect(adjusted.last, (openUtcMs: _open(28), price: range.last.price));
      await tap(undo);
      expect(lines().last, same(range));

      await tools();
      await tap(find.text(ar ? 'مثلث' : 'Triangle'));
      await fast(.22,.53);
      await fast(.49,.64);
      await fast(.65,.42);
      final triangle = lines().last;
      expect(triangle.kind,PineWitnessDrawingKind.triangle);
      await select(2);
      await editor();
      await tap(key('drawing-coordinate-basis'));
      await enter(key('drawing-coordinate-time-2'),at(20));
      await enter(key('drawing-coordinate-price-2'), ar ? '١٠٩٫١٢٥' : '109.125');
      await _capture(tester, figure, '$language-390-triangle-coordinate-editor');
      await tap(key('drawing-coordinate-apply'));
      final exact = lines().last;
      expect(exact.first,triangle.first);
      expect(exact.last,triangle.last);
      expect(exact.channelAnchor,(openUtcMs:_open(20),price:109.125));
      await tap(undo);
      expect(lines().last,same(triangle));

      await select(0);
      await tap(style);
      await tap(find.text(ar ? 'قفل موضع الرسم' : 'Lock drawing position'));
      expect(lines().first.positionLocked, isTrue);
      await tap(style);
      final blocked = key('drawing-exact-coordinates');
      expect(tester.widget<PreviewRow>(blocked).onTap, isNull);
      expect(lines().first.first, trend.first);
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      final magnet = key('drawing-raw-price-magnet');
      expect(tester.widget<PreviewAction>(magnet).selected, isFalse);
      final rawPane = tester.widget<PineViewportGesturePane>(pane);
      final rendered = tester.widget<CustomPaint>(candlePainter).painter!
          as PineWorkspaceCandlePainter;
      final bounds = tester.getRect(candlePainter);
      final sample = rendered.viewport.indexAt(x: bounds.width * .45,
          plotWidth: bounds.width, candleCount: rawPane.candles.length)!;
      final cash = rawPane.candles[sample].close;
      final open = rawPane.revealedOpenUtcMs[sample];
      expect(rawPane.revealedMarketCandles[sample].candle, same(rawPane.candles[sample]));
      final dx = rendered.viewport.chartX(index: sample,
          plotWidth: bounds.width, candleCount: rawPane.candles.length);
      final dy = rendered.scale.y(cash) + 1;
      Future<void> placeCross() async {
        await tools();
        await tap(find.text(ar ? 'خط متقاطع' : 'Cross line'));
        await tester.tapAt(bounds.topLeft + Offset(dx, dy));
        await tester.pumpAndSettle();
      }
      await placeCross();
      expect(lines().last.first.openUtcMs, open);
      expect(lines().last.first.price, isNot(cash));
      await tap(undo);
      await tap(magnet);
      expect(tester.widget<PreviewAction>(magnet).selected, isTrue);
      await placeCross();
      final crossed = lines().last;
      expect(crossed.kind, PineWitnessDrawingKind.crossLine);
      expect(crossed.first, (openUtcMs: open, price: cash));
      expect(crossed.last, crossed.first);
      await _capture(tester, figure, '$language-390-raw-price-magnet');
      await tap(undo);
      expect(lines().last, same(triangle));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
