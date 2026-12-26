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
  final fonts = Platform.environment['TRADELAB_PRICE_CHANNEL_FONT_DIR'];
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
    testWidgets('price parallel channel touch, boundaries and undo: $locale',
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
        final folder = Platform.environment['TRADELAB_PRICE_CHANNEL_RENDER'];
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
          find.text(ar ? 'قناة سعرية متوازية' : 'Price parallel channel'));
      await at(const Offset(58, 205));
      await at(const Offset(163, 172));
      await at(const Offset(109, 116));
      final initial = lines().single;
      expect(initial.kind.name, 'priceChannel');
      await at(const Offset(110, 157));
      expect(painter().selected, 0);
      final finger = await tester.startGesture(
          tester.getTopLeft(key('range-plot')) + const Offset(109, 116));
      await finger.moveBy(const Offset(0, -25));
      await tester.pump();
      await finger.moveBy(const Offset(0, -25));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      final edited = lines().single;
      expect(edited.first, initial.first);
      expect(edited.last, initial.last);
      expect(edited.channelAnchor!.price,
          greaterThan(initial.channelAnchor!.price));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));
      await at(const Offset(110, 157));
      await capture('midline');

      if (ar) await tap(find.byTooltip('الرسم المحدد'));
      if (ar) await tap(find.text('تنسيق الرسم'));
      if (!ar) await tap(find.byTooltip('Drawing style'));
      await tap(key('drawing-open-appearance'));
      await tap(key('drawing-appearance-channel-extend-left'));
      await tap(key('drawing-appearance-channel-extend-right'));
      await tap(key('drawing-appearance-channel-midline'));
      await capture('appearance');
      await tap(key('drawing-appearance-apply'));
      final extended = lines().single;
      final dynamic properties = extended;
      expect(properties.channelExtendLeft, isTrue);
      expect(properties.channelExtendRight, isTrue);
      expect(properties.channelMidline, isFalse);
      expect(find.semantics.byLabel(RegExp(r'^Δ \+')), findsOneWidget);
      await capture('applied');
      await menu();
      await tap(key('drawing-open-objects'));
      expect(find.text(ar ? 'قناة سعرية متوازية 1' : 'Price parallel channel 1'),
          findsOneWidget);
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));

      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final encoded = PineDrawingShelfCodec.encode(scope, [extended], times);
      final dynamic restored =
          PineDrawingShelfCodec.decode(scope, encoded, times).single;
      expect(restored.channelExtendLeft, isTrue);
      expect(restored.channelExtendRight, isTrue);
      expect(restored.channelMidline, isFalse);
      expect(restored.channelAnchor, initial.channelAnchor);
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines().single, same(initial));
      expect(tester.takeException(), isNull);
    });
  }
}
