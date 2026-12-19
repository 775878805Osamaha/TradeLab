import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';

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
  final output = Platform.environment['TRADELAB_DRAWING_LABELS_FULL_RENDER'];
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
  final fonts = Platform.environment['TRADELAB_DRAWING_LABELS_FONT_DIR'];
  // Load each test font once, before listeners for any rendered widget
  // exist. Per-test loads notify an already built previous route.
  setUpAll(() async {
    final sans = ByteData.sublistView(File(
      'test/fixtures/fonts/TradeLabWitnessSans-Regular.ttf',
    ).readAsBytesSync());
    for (final family in ['sans-serif', 'monospace', 'Roboto']) {
      await (FontLoader(family)..addFont(Future.value(sans))).load();
    }
    if (fonts == null) {
      // Flutter's default widget-test face does not provide a real Arabic
      // raster witness. CI always uses the checked-in, OFL test-only faces.
      for (final (family, file) in [
        ('DrawingLegendLatin', 'TradeLabWitnessSans-Regular.ttf'),
        ('DrawingLegendArabic', 'TradeLabWitnessArabic-Regular.ttf'),
      ]) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(
                File('test/fixtures/fonts/$file').readAsBytesSync(),
              ))))
            .load();
      }
      return;
    }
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
        'Preview chart keeps moved annotation cards and labels clear of the OHLC legend over synthetic candles (${ar ? 'ar' : 'en'})',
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
      final figure = find.byKey(const Key('drawing-labels-full-chart'));
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('drawing-labels-full-chart'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
            ar ? Brightness.dark : Brightness.light,
            fontFamily: fonts == null
                ? (ar ? 'DrawingLegendArabic' : 'DrawingLegendLatin')
                : 'NotoSans-Regular',
            fontFamilyFallback: fonts == null
                ? const ['DrawingLegendLatin', 'DrawingLegendArabic']
                : const ['NotoSansArabic-Regular'],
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
      final semantics = tester.ensureSemantics();
      try {
        final inspectionRuler = key('pine-witness-rulers');
        final inspectionLegend = key('compact-chart-ohlc-legend');
        final region = tester.getRect(inspectionRuler);
        await tester.longPressAt(
            region.topLeft + Offset(region.width * .58, region.height * .54));
        await tester.pumpAndSettle();
        final inspected = tester.widget<CustomPaint>(inspectionLegend).painter!
            as PineWitnessLegendPainter;
        final description = inspected
            .semanticsBuilder!(tester.getSize(inspectionLegend))
            .single
            .properties
            .label!;
        expect(
            description, contains(ar ? 'الشمعة المحددة' : 'Inspected candle'));
        // CustomPainter semantics are native child nodes, not Widgets.
        // Traverse the actual semantics tree rather than searching Elements.
        final rootNode = tester.binding.renderViews.single.owner!
            .semanticsOwner!.rootSemanticsNode!;
        final matches = <SemanticsNode>[];
        void visit(SemanticsNode node) {
          if (node.getSemanticsData().label.contains(description))
            matches.add(node);
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        visit(rootNode);
        expect(matches, hasLength(1));
        final candles = tester.widget<PineViewportGesturePane>(pane).candles;
        final chosen =
            candles.indexWhere((candle) => identical(candle, inspected.candle));
        expect(chosen, inInclusiveRange(0, 34));
        expect(
            description,
            contains(DateTime.fromMillisecondsSinceEpoch(
                    1700000000000 + chosen * 300000,
                    isUtc: true)
                .toIso8601String()));
        expect(
            description,
            contains(inspected.scale
                .axisLabel(inspected.candle.close, inspected.chrome.digits)));
        await _capture(tester, figure, '$language-390-semantic-inspection');
      } finally {
        semantics.dispose();
      }
      await tools();
      await tap(find.text(ar ? 'نص ثابت على الشاشة' : 'Anchored text'));
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      final legend = find.byKey(const ValueKey('compact-chart-ohlc-legend'));
      expect(legend, findsOneWidget);
      final legendPainter = tester.widget<CustomPaint>(legend).painter!
          as PineWitnessLegendPainter;
      final bounds = tester.getRect(ruler);
      final plotHeight = tester.getSize(legend).height;
      final protected = PineWitnessLegendPainter.compactBandHeight(
          plotHeight, legendPainter.volume != null);
      expect(protected, greaterThan(0));
      final summary =
          legendPainter.semanticsBuilder!(tester.getSize(legend)).single;
      expect(summary.key, const ValueKey('preview34-ohlc-inspection-semantic'));
      expect(summary.rect.height, protected);
      expect(summary.properties.textDirection,
          ar ? TextDirection.rtl : TextDirection.ltr);
      expect(summary.properties.label,
          contains(ar ? 'أحدث شمعة متاحة' : 'Latest available candle'));
      expect(
          summary.properties.label,
          contains(DateTime.fromMillisecondsSinceEpoch(
                  1700000000000 + 35 * 300000,
                  isUtc: true)
              .toIso8601String()));
      expect(
          summary.properties.label,
          contains(legendPainter.scale.axisLabel(
              legendPainter.candle.close, legendPainter.chrome.digits)));
      Future<void> fast(double x, double y) async {
        await tester.tapAt(
            bounds.topLeft + Offset(x * bounds.width, y * bounds.height));
        await tester.pump(const Duration(milliseconds: 20));
      }

      // The portable subset deliberately has a small Arabic cmap. The
      // title below is real Arabic and every codepoint is in that font.
      // Keep the longer full-Noto phrase for reproducing the visual witness.
      final content = ar
          ? (fonts == null
              ? 'سعر الأصل: ١٢٣'
              : 'ملاحظة: لا تغطّي بيانات الشمعة')
          : 'Keep the OHLC readable';
      await fast(.29, .025);
      await tester.pumpAndSettle();
      await tester.enterText(key('annotation-text-field'), content);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(key('annotation-text-apply'));
      expect(lines().single.note, content);

      final overlay = tester.widget<CustomPaint>(plot).painter!;
      final paintSize = tester.getSize(legend);
      final imageSize =
          Size(paintSize.width.ceilToDouble(), paintSize.height.ceilToDouble());
      final data = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        overlay.paint(ui.Canvas(recorder), paintSize);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
            imageSize.width.toInt(), imageSize.height.toInt());
        try {
          return (await image.toByteData())!;
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
      final width = imageSize.width.toInt(), height = imageSize.height.toInt();
      int pixels(int top, int bottom) {
        var count = 0;
        for (var y = top; y < bottom; y++) {
          for (var x = 0; x < width; x++) {
            if (data!.getUint8((y * width + x) * 4 + 3) != 0) count++;
          }
        }
        return count;
      }

      final upper = pixels(0, protected.toInt());
      final lower = pixels(protected.toInt(), height);

      await tools();
      await tap(find
          .text(ar ? 'مروحة مقاومة فيبوناتشي' : 'Fib speed resistance fan'));
      await fast(.11, .41);
      await fast(.57, .19);
      expect(lines(), hasLength(2));
      expect(lines()[1].kind.name, 'fibSpeedFan');
      await _capture(tester, figure, '$language-390-legend-and-drawings');

      debugPrint(
          '$language annotation alpha pixels: inside OHLC $upper; below $lower');
      expect(upper, 0, reason: 'annotation pixels written inside OHLC band');
      expect(lower, greaterThan(36), reason: 'annotation must remain painted');
      await tools();
      await tap(key('drawing-open-objects'));
      await tap(key('drawing-object-select-0'));
      final selectedPainter = tester.widget<CustomPaint>(plot).painter!;
      final card = selectedPainter.semanticsBuilder!(paintSize)
          .singleWhere((node) => node.properties.label == content)
          .rect;
      expect(card.top, greaterThanOrEqualTo(protected));
      final coordinate = tester.getTopLeft(plot) + card.center;
      int? selected() =>
          (tester.widget<CustomPaint>(plot).painter as dynamic).selected
              as int?;
      expect(selected(), 0);
      await fast(.73, .90);
      // Selection outside drawing mode waits for the existing double-tap
      // recognizer; tools still use the unmodified quick-placement route.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(selected(), isNull);
      await tester.tapAt(coordinate);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(selected(), 0);
      expect(lines().first.note, content);
      await _capture(tester, figure, '$language-390-card-selected');
      final old = lines().first;
      final fan = lines()[1];
      final move = await tester.startGesture(coordinate);
      for (var i = 0; i < 4; i++) {
        await move.moveBy(const Offset(9, 4));
        await tester.pump();
      }
      await move.up();
      await tester.pumpAndSettle();
      expect(lines().first.plotTextAnchor!.fraction.dx,
          greaterThan(old.plotTextAnchor!.fraction.dx));
      expect(lines()[1], same(fan));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().first, same(old));
      expect(candlePainter, findsOneWidget);
      expect(marketLoads, 1);
      expect(accountOpens, 0);
      expect(find.byType(Preview34ChartScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
