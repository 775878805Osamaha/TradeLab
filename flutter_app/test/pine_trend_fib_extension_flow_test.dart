import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

Finder key(String name) => find.byKey(ValueKey(name));

void main() {
  final fonts = Platform.environment['TRADELAB_FIB_EXTENSION_FONT_DIR'];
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
    testWidgets('trend-based fib extension anchors, levels and undo: $locale',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(locale == 'ar' ? 280 : 390, 690);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final ar = locale == 'ar';
      final theme = preview34Theme(ar ? Brightness.dark : Brightness.light);
      final times =
          List.generate(100, (i) => i * 60000 + (i >= 80 ? 3600000 : 0));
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
          home: Scaffold(
              body: PineViewportGesturePane(
            drawingWitness: true,
            candles: List.filled(100, const TradeCandle(110, 160, 90, 120)),
            revealedOpenUtcMs: times,
            witnessStyle: const PineViewportWitnessStyle(
                reserveCompactLegend: true, editDrawings: true),
            plot: (_, __, ___) => const SizedBox.expand(key: Key('range-plot')),
          )),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> capture(String stage) async {
        final folder = Platform.environment['TRADELAB_FIB_EXTENSION_RENDER'];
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
      await tap(
          find.text(ar ? 'امتداد فيبوناتشي' : 'Trend-based Fib extension'));
      await at(const Offset(45, 385));
      await at(const Offset(108, 245));
      await at(const Offset(145, 365));
      final initial = lines().single;
      expect(initial.kind.name, 'fibExtension');
      await at(const Offset(168, 278));
      expect(painter().selected, 0);
      final finger = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) + const Offset(145, 365));
      await finger.moveBy(const Offset(0, -26));
      await tester.pump();
      await finger.moveBy(const Offset(0, -26));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      final moved = lines().single;
      expect(moved.first, initial.first);
      expect(moved.last, initial.last);
      expect(moved.channelAnchor!.price,
          greaterThan(initial.channelAnchor!.price));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));
      await at(const Offset(168, 278));

      Future<void> style() async {
        if (ar) await tap(find.byTooltip('الرسم المحدد'));
        if (ar) await tap(find.text('تنسيق الرسم'));
        if (!ar) await tap(find.byTooltip('Drawing style'));
      }

      await style();
      await tap(find
          .text(ar ? 'تعديل المستويات والأسماء' : 'Edit levels and labels'));
      await tester.ensureVisible(key('fib-level-ratio-2'));
      await tester.enterText(key('fib-level-ratio-2'), ar ? '١٢٥' : '125');
      await tester.enterText(
          key('fib-level-name-2'), ar ? 'مستوى مراقبة' : 'Watch level');
      await tap(key('fib-level-apply'));
      final named = lines().single;
      expect(named.levels.ratios[2], 1.25);
      expect(named.levels.names[2], ar ? 'مستوى مراقبة' : 'Watch level');
      expect(
          find.semantics.byLabel(
              RegExp(ar ? '125.0%.*مستوى مراقبة' : '125.0%.*Watch level')),
          findsOneWidget);
      await capture('named');

      await style();
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-fib-reverse'));
      await tap(key('drawing-appearance-fib-keep-guide'));
      await tap(key('drawing-appearance-fib-price-labels'));
      await capture('settings');
      await tap(key('drawing-appearance-apply'));
      final dynamic tuned = lines().single;
      expect(tuned.fibReverse, isTrue);
      expect(tuned.fibGuide, isFalse);
      expect(tuned.fibPrices, isFalse);
      await capture('reversed');

      await style();
      await tap(key('drawing-exact-coordinates'));
      await tap(key('drawing-coordinate-basis'));
      await tester.enterText(
          key('drawing-coordinate-price-2'), ar ? '١٢٣٫٧٥' : '123.75');
      await tester.pump();
      await capture('exact-projection-anchor');
      await tap(key('drawing-coordinate-apply'));
      final precise = lines().single;
      expect(precise.channelAnchor!.price, 123.75);
      expect(precise.channelAnchor!.openUtcMs, tuned.channelAnchor.openUtcMs);
      expect(precise.first, tuned.first);
      expect(precise.last, tuned.last);
      expect(precise.fibReverse, true);
      expect(precise.levels.ratios[2], 1.25);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(tuned));

      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final encoded = PineDrawingShelfCodec.encode(scope, lines(), times);
      final dynamic restored =
          PineDrawingShelfCodec.decode(scope, encoded, times).single;
      expect(restored.fibReverse, isTrue);
      expect(restored.fibGuide, isFalse);
      expect(restored.fibPrices, isFalse);
      expect(restored.levels.ratios[2], 1.25);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(named));
      expect(tester.takeException(), isNull);
    });
  }
}
