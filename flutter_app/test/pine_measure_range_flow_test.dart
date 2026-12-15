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
  final fonts = Platform.environment['TRADELAB_RANGE_FONT_DIR'];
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
    testWidgets('touch range tools, settings and undo: $locale',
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
        final folder = Platform.environment['TRADELAB_RANGE_RENDER'];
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
      await tap(find.text(ar ? 'نطاق السعر' : 'Price range'));
      await at(const Offset(92, 266));
      await at(const Offset(92, 145));
      final price = lines().single;
      expect(price.kind.name, 'priceRange');
      expect(price.first.openUtcMs, price.last.openUtcMs);
      final measure = price.measurement(times)!;
      expect(measure.delta, greaterThan(0));
      expect(measure.bars, 0);

      await menu();
      await tap(find.text(ar ? 'نطاق الوقت' : 'Time range'));
      await at(const Offset(154, 370));
      await at(const Offset(32, 370));
      final date = lines().last;
      expect(date.kind.name, 'timeRange');
      expect(date.first.price, date.last.price);
      expect(date.measurement(times)!.milliseconds, lessThan(0));
      expect(date.measurement(times)!.delta, 0);
      await at(const Offset(85, 370));
      expect(painter().selected, 1);
      final dateLabel =
          (date as dynamic).rangeLabel(times, arabic: ar) as String;
      expect(find.semantics.byLabel(dateLabel), findsOneWidget);
      await capture('applied');

      if (ar) await tap(find.byTooltip('الرسم المحدد'));
      if (ar) await tap(find.text('تنسيق الرسم'));
      if (!ar) await tap(find.byTooltip('Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-fill-strong'));
      await tap(key('drawing-appearance-pattern-dashed'));
      await tap(key('drawing-appearance-apply'));
      final styled = lines().last;
      expect(styled.fill.name, 'strong');
      expect(styled.pattern.name, 'dashed');
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final encoded =
          PineDrawingShelfCodec.encode(scope, [price, styled], times);
      final restored = PineDrawingShelfCodec.decode(scope, encoded, times);
      expect(
          restored.map((line) => line.kind.name), ['priceRange', 'timeRange']);
      expect(restored.last.fill.name, 'strong');
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().last, same(date));
      await at(const Offset(92, 205));
      expect(painter().selected, 0);
      final handle = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) + const Offset(92, 145));
      await handle.moveBy(const Offset(0, -30));
      await tester.pump();
      await handle.moveBy(const Offset(0, -30));
      await tester.pump();
      await handle.up();
      await tester.pumpAndSettle();
      expect(lines().first.first, price.first);
      expect(lines().first.last.openUtcMs, price.last.openUtcMs);
      expect(lines().first.last.price, greaterThan(price.last.price));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().first, same(price));
      expect(tester.takeException(), isNull);
    });
  }
}
