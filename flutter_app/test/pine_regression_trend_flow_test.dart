import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

Finder key(String name) => find.byKey(ValueKey(name));

void main() {
  final fonts = Platform.environment['TRADELAB_REGRESSION_FONT_DIR'];
  if (fonts != null) {
    setUpAll(() async {
      for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
        final loader = FontLoader(name)
          ..addFont(Future.value(ByteData.sublistView(
            File('$fonts/$name.ttf').readAsBytesSync(),
          )));
        await loader.load();
      }
    });
  }
  for (final locale in ['en', 'ar']) {
    testWidgets('raw Regression trend touch and undo: $locale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(locale == 'ar' ? 280 : 390, 690);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final ar = locale == 'ar';
      final theme = preview34Theme(ar ? Brightness.dark : Brightness.light);
      final times =
          List.generate(100, (i) => i * 60000 + (i >= 80 ? 3600000 : 0));
      final bars = List.generate(
          100,
          (i) => TradeCandle(
              122 + i * .12 + i % 4, 149, 105, 111 + i * .22 + i % 3 * 2.3));
      late ChartViewport view;
      late ChartPriceScale priceScale;
      late Size plot;
      final pane = Function.apply(PineViewportGesturePane.new, [], {
        #drawingWitness: true,
        if (Platform.environment['TRADELAB_REGRESSION_BASELINE'] != '1')
          #regressionWitness: true,
        #candles: bars,
        #displayScaleCandles:
            List.filled(100, const TradeCandle(110, 160, 90, 120)),
        #revealedOpenUtcMs: times,
        #witnessStyle: const PineViewportWitnessStyle(
            reserveCompactLegend: true, editDrawings: true),
        #plot: (ChartViewport v, ChartPriceScale s, Size size) {
          view = v;
          priceScale = s;
          plot = size;
          return const SizedBox.expand(key: Key('range-plot'));
        },
      }) as Widget;
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('range-capture'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: fonts == null
              ? theme
              : theme.copyWith(
                  textTheme: theme.textTheme.apply(
                      fontFamily: 'NotoSans-Regular',
                      fontFamilyFallback: const ['NotoSansArabic-Regular']),
                ),
          home: Scaffold(body: pane),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> capture(String stage) async {
        final folder = Platform.environment['TRADELAB_REGRESSION_RENDER'];
        if (folder == null) return;
        final box =
            tester.renderObject<RenderRepaintBoundary>(key('range-capture'));
        await tester.runAsync(() async {
          final image = await box.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/$locale-$stage.png').writeAsBytesSync(
              bytes.buffer
                  .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      Future<void> tap(Finder f) async {
        expect(f, findsOneWidget);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> at(Offset pos) async {
        await tester.tapAt(tester.getTopLeft(key('range-plot')) + pos);
        await tester.pumpAndSettle(const Duration(milliseconds: 350));
      }

      Future<void> menu() =>
          tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      dynamic painter() => tester
          .widget<CustomPaint>(find.byWidgetPredicate((w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_TrendPainter'))
          .painter;
      List<PineWitnessTrend> lines() =>
          painter().lines as List<PineWitnessTrend>;

      await menu();
      await capture('tools');
      await tap(find.text(ar ? 'اتجاه الانحدار' : 'Regression trend'));
      // Tap Y is deliberately not on the result; only bar ordinals fit.
      await at(const Offset(48, 100));
      await at(const Offset(160, 110));
      final initial = lines().single;
      expect(initial.kind.name, 'regression');
      final start = times.indexOf(initial.first.openUtcMs);
      final end = times.indexOf(initial.last.openUtcMs);
      final centerX = (view.chartX(
                  index: start,
                  plotWidth: plot.width,
                  candleCount: times.length) +
              view.chartX(
                  index: end,
                  plotWidth: plot.width,
                  candleCount: times.length)) /
          2;
      final meanX = (start + end) / 2;
      // The fit is narrow; use the fitted center from an independent mean.
      final mean = List.generate(end - start + 1, (i) => bars[start + i].close)
              .reduce((a, b) => a + b) /
          (end - start + 1);
      await at(Offset(centerX, priceScale.y(mean)));
      expect(painter().selected, 0);
      expect(find.semantics.byLabel(RegExp(r'^σ ')), findsOneWidget);
      await capture('close-fit');

      if (ar) await tap(find.byTooltip('الرسم المحدد'));
      if (ar) await tap(find.text('تنسيق الرسم'));
      if (!ar) await tap(find.byTooltip('Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-regression-open'));
      await tap(key('drawing-appearance-regression-upper-3'));
      await tap(key('drawing-appearance-regression-lower-0'));
      await capture('settings');
      await tap(key('drawing-appearance-apply'));
      final changed = lines().single;
      final dynamic properties = changed;
      expect((properties.regressionSource as Enum).name, 'open');
      expect(properties.regressionUpper, 3);
      expect(properties.regressionLower, 0);
      expect(changed.first, initial.first);
      expect(changed.last, initial.last);
      await capture('open-fit');

      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final encoded = PineDrawingShelfCodec.encode(scope, [changed], times);
      final dynamic restored =
          PineDrawingShelfCodec.decode(scope, encoded, times).single;
      expect((restored.regressionSource as Enum).name, 'open');
      expect(restored.regressionUpper, 3);
      expect(restored.regressionLower, 0);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));

      await at(Offset(centerX, priceScale.y(mean)));
      final movingX = view.chartX(
          index: end, plotWidth: plot.width, candleCount: times.length);
      final prices = [for (var i = start; i <= end; i++) bars[i].close];
      final cov = prices.indexed.fold(
          0.0,
          (sum, value) =>
              sum + (value.$1 - (end - start) / 2) * (value.$2 - mean));
      final n = prices.length;
      final y =
          priceScale.y(mean + cov / (n * (n * n - 1) / 12) * (end - meanX));
      final gesture = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) + Offset(movingX, y));
      await gesture.moveBy(const Offset(-30, 15));
      await tester.pump();
      await gesture.moveBy(const Offset(-30, 15));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(lines().single.first, initial.first);
      expect(lines().single.last.openUtcMs, lessThan(initial.last.openUtcMs));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));
      expect(tester.takeException(), isNull);
    });
  }
}
