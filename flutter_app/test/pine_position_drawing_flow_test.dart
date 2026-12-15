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
  final fonts = Platform.environment['TRADELAB_POSITION_FONT_DIR'];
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
  for (final (locale, width) in [
    ('en', 390.0),
    ('ar', 390.0),
    ('en', 320.0),
    ('ar', 320.0)
  ]) {
    testWidgets(
        'visual position zones, separate handles, price editor and undo: $locale at $width dp',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 690);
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
        final folder = Platform.environment['TRADELAB_POSITION_RENDER'];
        if (folder == null) return;
        final box =
            tester.renderObject<RenderRepaintBoundary>(key('range-capture'));
        await tester.runAsync(() async {
          final image = await box.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/$locale-${width.toInt()}-$stage.png')
                .writeAsBytesSync(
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
      await tap(find.text(ar ? 'رسم مركز بيع' : 'Long position drawing'));
      expect(find.text(ar ? 'حدّد سعر الدخول' : 'Place the entry'),
          findsOneWidget);
      await at(const Offset(57, 245));
      expect(
          find.text(ar ? 'حدّد سعر الوقف' : 'Place the stop'), findsOneWidget);
      await at(Offset(110, ar ? 320 : 175));
      expect(lines(), isEmpty);
      expect(
          find.text(ar ? 'حدّد سعر الوقف' : 'Place the stop'), findsOneWidget);
      await at(Offset(110, ar ? 135 : 360));
      expect(find.text(ar ? 'حدّد سعر الهدف' : 'Place the target'),
          findsOneWidget);
      await at(Offset(155, ar ? 390 : 126));
      final initial = lines().single;
      expect(initial.kind.name, ar ? 'shortPosition' : 'longPosition');
      await at(const Offset(111, 204));
      expect(painter().selected, 0);
      expect(
          find.semantics
              .byLabel(RegExp(ar ? '^العائد ÷ المخاطرة' : '^Reward ÷ risk')),
          findsOneWidget);
      await capture('placed');
      final finger = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) + Offset(155, ar ? 390 : 126));
      await finger.moveBy(Offset(0, ar ? 28 : -28));
      await tester.pump();
      await finger.moveBy(Offset(0, ar ? 28 : -28));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      final changed = lines().single;
      expect(changed.first, initial.first);
      expect(changed.last, initial.last);
      expect(
          changed.channelAnchor!.price,
          ar
              ? lessThan(initial.channelAnchor!.price)
              : greaterThan(initial.channelAnchor!.price));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));

      await at(const Offset(111, 204));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      await tap(key('drawing-position-prices'));
      await tester.enterText(key('position-price-entry'), ar ? '١٢٠' : '120');
      await tester.enterText(key('position-price-stop'), ar ? '١٣٥' : '100');
      await tester.enterText(key('position-price-target'), ar ? '١٢٠' : '120');
      await tap(key('position-price-apply'));
      expect(key('position-invalid-prices'), findsOneWidget);
      expect(lines().single, same(initial));
      await tester.enterText(key('position-price-target'), ar ? '٩٠' : '160');
      await capture('prices');
      await tap(key('position-price-apply'));
      final exact = lines().single;
      expect(exact.first.price, 120);
      expect(exact.last.price, ar ? 135 : 100);
      expect(exact.channelAnchor!.price, ar ? 90 : 160);
      expect(exact.first.openUtcMs, initial.first.openUtcMs);
      expect(exact.last.openUtcMs, initial.last.openUtcMs);
      expect(exact.channelAnchor!.openUtcMs, initial.channelAnchor!.openUtcMs);
      expect(
          find.semantics
              .byLabel(ar ? 'العائد ÷ المخاطرة: 2.00' : 'Reward ÷ risk: 2.00'),
          findsOneWidget);
      await capture('ratio');

      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final encoded = PineDrawingShelfCodec.encode(scope, [exact], times);
      final restored =
          PineDrawingShelfCodec.decode(scope, encoded, times).single;
      expect(restored.kind, exact.kind);
      expect(restored.first, exact.first);
      expect(restored.last, exact.last);
      expect(restored.channelAnchor, exact.channelAnchor);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));
      expect(tester.takeException(), isNull);
    });
  }
}
