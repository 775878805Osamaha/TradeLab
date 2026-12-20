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
  final fonts = Platform.environment['TRADELAB_AVWAP_FONT_DIR'];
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
    testWidgets('Anchored VWAP raw volume, source, edit and undo: $locale',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(locale == 'ar' ? 280 : 390, 690);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final ar = locale == 'ar';
      final theme = preview34Theme(ar ? Brightness.dark : Brightness.light);
      final times = List.generate(100, (i) => i * 60000);
      final bars = List.generate(
          100,
          (i) => TradeCandle(115 + i * .17, 140 + i * .2, 100 + i * .11,
              111 + i * .22 + i % 3 * 2.3,
              sourceVolume: (i % 7 + 1).toDouble()));
      late ChartViewport view;
      late ChartPriceScale priceScale;
      late Size plot;
      var provenance = true;
      var visibleBars = bars;
      var visibleTimes = times;
      Widget pane() => Function.apply(PineViewportGesturePane.new, [], {
            #key: ValueKey(provenance),
            #drawingWitness: true,
            if (Platform.environment['TRADELAB_AVWAP_BASELINE'] != '1')
              #anchoredVwapWitness: provenance,
            #candles: visibleBars,
            #displayScaleCandles:
                List.filled(100, const TradeCandle(110, 160, 90, 120)),
            #revealedOpenUtcMs: visibleTimes,
            #anchoredVwapIntervalMs: 60000,
            #witnessStyle: const PineViewportWitnessStyle(
                reserveCompactLegend: true, editDrawings: true),
            #plot: (ChartViewport v, ChartPriceScale s, Size size) {
              view = v;
              priceScale = s;
              plot = size;
              return const SizedBox.expand(key: Key('range-plot'));
            },
          }) as Widget;
      Future<void> mount() async {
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
            home: Scaffold(body: pane()),
          ),
        ));
        await tester.pumpAndSettle();
      }

      await mount();

      Future<void> capture(String stage) async {
        final folder = Platform.environment['TRADELAB_AVWAP_RENDER'];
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
      await tap(find.text(ar ? 'متوسط مرجّح بالحجم من نقطة' : 'Anchored VWAP'));
      // Arbitrary tap height must not enter the AVWAP price.
      await at(const Offset(85, 95));
      final initial = lines().single;
      expect(initial.kind.name, 'anchoredVwap');
      final start = times.indexOf(initial.first.openUtcMs);
      final x = view.chartX(
          index: start, plotWidth: plot.width, candleCount: times.length);
      final candle = bars[start];
      final y = priceScale.y((candle.high + candle.low + candle.close) / 3);
      await at(Offset(x, y));
      expect(painter().selected, 0);
      final weighted = bars.skip(start).fold(
          (numerator: 0.0, volume: 0.0),
          (sum, bar) => (
                numerator: sum.numerator +
                    (bar.high + bar.low + bar.close) / 3 * bar.sourceVolume!,
                volume: sum.volume + bar.sourceVolume!
              ));
      final expected =
          (weighted.numerator / weighted.volume).toStringAsPrecision(6);
      expect(
          find.semantics.byLabel(RegExp('^AVWAP $expected')), findsOneWidget);
      await capture('hlc3');

      if (ar) await tap(find.byTooltip('الرسم المحدد'));
      if (ar) await tap(find.text('تنسيق الرسم'));
      if (!ar) await tap(find.byTooltip('Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-vwap-close'));
      await capture('source');
      await tap(key('drawing-appearance-apply'));
      final configured = lines().single;
      final dynamic source = configured;
      expect((source.anchoredVwapSource as Enum).name, 'close');
      expect(configured.first, initial.first);
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final stored = PineDrawingShelfCodec.encode(scope, [configured], times);
      final dynamic recovered =
          PineDrawingShelfCodec.decode(scope, stored, times).single;
      expect((recovered.anchoredVwapSource as Enum).name, 'close');
      await capture('close');
      final finger = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) +
              Offset(x, priceScale.y(candle.close)));
      await finger.moveBy(const Offset(28, 8));
      await tester.pump();
      await finger.moveBy(const Offset(28, 8));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(
          lines().single.first.openUtcMs, greaterThan(initial.first.openUtcMs));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(configured));

      final missing = bars[96];
      visibleBars = [...bars]..[96] = TradeCandle(
          missing.open, missing.high, missing.low, missing.close);
      await mount();
      expect(lines().single, same(configured));
      await menu();
      await tap(key('drawing-open-objects'));
      expect(find.text(ar ? 'توقّف عند حجم مفقود' : 'Stopped at missing volume'),
          findsOneWidget);
      await capture('volume-gap');
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));

      visibleBars = bars;
      // The first unseen UTC interval is not zero-volume data. The same
      // selected drawing keeps its identity while its scope becomes partial.
      visibleTimes = [
        for (var i = 0; i < times.length; i++)
          times[i] + (i >= 96 ? 60000 : 0),
      ];
      await mount();
      expect(lines().single, same(configured));
      await menu();
      await tap(key('drawing-open-objects'));
      expect(find.text(ar ? 'توقّف عند فجوة في الشموع' : 'Stopped at a candle gap'),
          findsOneWidget);
      await capture('candle-gap');
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));

      provenance = false;
      await mount();
      await menu();
      expect(tester.widget<PreviewRow>(key('drawing-anchored-vwap')).onTap,
          isNull);
      expect(
          find.text(
              ar ? 'يلزم حجم تداول موثّق' : 'Verified traded volume required'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
