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
  final output = Platform.environment['TRADELAB_DIRECTION_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_DIRECTION_FONT_DIR'];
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
        'Preview chart draws two-anchor annotations over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('direction-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('direction-full-chart'),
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
      final arrow = find.text(ar ? 'سهم' : 'Arrow');
      expect(arrow, findsOneWidget);
      await tap(arrow);
      await place(.22, .37);
      await place(.63, .18);
      expect(lines().single.kind.name, 'arrow');
      await tools();
      await tap(find.text(ar ? 'زاوية الاتجاه' : 'Trend angle'));
      await place(.23, .58);
      await place(.61, .43);
      expect(lines().last.kind.name, 'trendAngle');
      expect(lines(), hasLength(2));
      final original = lines().first;
      await _capture(tester, figure, '$language-390-annotations');

      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-duplicate-0'));
      expect(lines(), hasLength(3));
      expect(identical(lines().last, original), isFalse);
      expect(lines().last.first, original.first);
      expect(lines().last.last, original.last);
      await tap(key('drawing-object-visibility-2'));
      expect(lines().last.hidden, isTrue);
      expect(lines().first.hidden, isFalse);
      await _capture(tester, figure, '$language-390-objects');
      await tap(key('drawing-object-delete-2'));
      await tap(key('drawing-object-confirm-delete'));
      expect(lines(), hasLength(2));
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      await tap(undo);
      expect(lines(), hasLength(3));
      expect(lines().last.hidden, isTrue);
      await tap(undo);
      expect(lines().last.hidden, isFalse);
      await tap(undo);
      expect(lines(), hasLength(2));
      final originalAngle = lines().last;
      if (ar) {
        final scale = find.byTooltip('مقياس السعر');
        await tap(scale);
        await tap(find.text('لوغاريتمي'));
        await tap(scale);
        await tap(find.text('عكس مقياس السعر'));
      }
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      final style = find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style');
      final input = key('drawing-angle-value');
      Future<void> editor() async {
        await tap(style);
        await tap(key('drawing-exact-angle'));
      }

      await editor();
      await tester.enterText(input, ar ? '−١٢٫٥' : '22.5');
      await tap(key('drawing-angle-cancel'));
      expect(lines().last, same(originalAngle));

      await editor();
      await tester.enterText(input, '90');
      await tap(key('drawing-angle-apply'));
      expect(input, findsOneWidget);
      expect(lines().last, same(originalAngle));
      await tester.enterText(input, ar ? '−١٢٫٥' : '22.5');
      await tester.pumpAndSettle();
      await _capture(tester, figure, '$language-390-angle-editor');
      await tap(key('drawing-angle-apply'));
      expect(input, findsNothing);
      final angle = lines().last;
      expect(angle.first, originalAngle.first);
      expect(angle.last.openUtcMs, originalAngle.last.openUtcMs);
      expect(angle.last.price, isNot(originalAngle.last.price));
      expect(lines().first, same(original));
      final rendered =
          tester.widget<CustomPaint>(candlePainter).painter! as PineWorkspaceCandlePainter;
      final times = _fixture(tradeSymbols[4], '5m', ar)
          .candles.map((c) => c.openUtcMs).toList();
      final projected = angle.endpoints(times, rendered.viewport, rendered.scale,
          tester.getSize(candlePainter))!;
      expect(pineProjectedTrendAngle(projected.$1, projected.$2),
          closeTo(ar ? -12.5 : 22.5, 1e-7));
      if (ar) {
        expect(rendered.scale.usesLogarithmic, isTrue);
        expect(rendered.scale.inverted, isTrue);
      }
      const scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final shelf = PineDrawingShelfCodec.encode(scope, [angle], times);
      expect(PineDrawingShelfCodec.decode(scope, shelf, times).single.last, angle.last);
      expect(angle.endpoints(times.takeWhile((t) => t < angle.last.openUtcMs)
          .toList(), rendered.viewport, rendered.scale, tester.getSize(candlePainter)), isNull);
      await _capture(tester, figure, '$language-390-angle-final');
      await tap(undo);
      expect(lines().last, same(originalAngle));
      // Undo intentionally clears selection; re-select before opening style.
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-1'));
      await tap(style);
      await tap(find.text(ar ? 'قفل موضع الرسم' : 'Lock drawing position'));
      final locked = lines().last;
      expect(locked.positionLocked, isTrue);
      await tap(style);
      expect(tester.widget<PreviewRow>(key('drawing-exact-angle')).onTap, isNull);
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      expect(lines().last, same(locked));

      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
