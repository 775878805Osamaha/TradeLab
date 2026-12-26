import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

Finder key(String name) => find.byKey(ValueKey(name));

void main() {
  final fonts = Platform.environment['TRADELAB_OBJECT_FONT_DIR'];
  if (fonts != null) {
    setUpAll(() async {
      for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
        final loader = FontLoader(name)
          ..addFont(Future.value(ByteData.sublistView(
            File('$fonts/$name.ttf').readAsBytesSync(),
          )));
        await loader.load();
      }
      final icons = Platform.environment['EVIDENCE_ICONS'];
      if (icons != null) {
        final loader = FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(
            File(icons).readAsBytesSync(),
          )));
        await loader.load();
      }
    });
  }
  for (final locale in ['en', 'ar']) {
    testWidgets('object manager visibility, selection and undo: $locale',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(locale == 'ar' ? 280 : 390, 690);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final ar = locale == 'ar';
      final theme = preview34Theme(ar ? Brightness.dark : Brightness.light);
      final candles = List.filled(180, const TradeCandle(110, 160, 90, 120));
      final times = List.generate(180, (i) => i * 60000);
      final shown = ValueNotifier(180);
      addTearDown(shown.dispose);
      double scrollBars = 0;
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('object-capture'),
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
              body: ValueListenableBuilder<int>(
            valueListenable: shown,
            builder: (_, count, __) => PineViewportGesturePane(
              drawingWitness: true,
              seriesIdentity: 'revealed-test-prefix',
              candles: candles.take(count).toList(),
              revealedOpenUtcMs: times.take(count).toList(),
              witnessStyle: const PineViewportWitnessStyle(
                reserveCompactLegend: true,
                editDrawings: true,
              ),
              plot: (ChartViewport viewport, _, __) {
                scrollBars = viewport.scrollBars;
                return const SizedBox.expand(key: Key('object-plot'));
              },
            ),
          )),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> capture(String state) async {
        final folder = Platform.environment['TRADELAB_OBJECT_RENDER'];
        if (folder == null) return;
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(key('object-capture'));
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/$locale-$state.png').writeAsBytesSync(bytes.buffer
                .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      Future<void> tap(Finder finder) async {
        expect(finder, findsOneWidget);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> at(Offset point) async {
        await tester.tapAt(tester.getTopLeft(key('object-plot')) + point);
        await tester.pumpAndSettle(const Duration(milliseconds: 360));
      }

      Future<void> tools() =>
          tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      Future<void> manager() async {
        await tools();
        await tap(key('drawing-open-objects'));
      }

      dynamic painter() => tester
          .widget<CustomPaint>(find.byWidgetPredicate((w) =>
              w is CustomPaint &&
              w.painter.runtimeType.toString() == '_TrendPainter'))
          .painter;
      List<PineWitnessTrend> lines() =>
          painter().lines as List<PineWitnessTrend>;

      await tools();
      await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
      await at(const Offset(55, 138));
      await at(const Offset(174, 288));
      await tools();
      await tap(find.text(ar ? 'خط متقاطع' : 'Cross line'));
      await at(const Offset(188, 405));
      await at(const Offset(111, 204));
      expect(painter().selected, 0);
      final original = lines().toList(growable: false);
      await tools();
      await capture('tools');
      await tap(key('drawing-open-objects'));
      await capture('objects');

      final search = key('drawing-object-search');
      Future<void> filter(String text) async {
        await tester.ensureVisible(search);
        await tester.enterText(search, text);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }
      await filter(ar ? 'خَط متقاطع' : 'CrOsS LiNe');
      expect(key('drawing-object-visibility-0'), findsNothing);
      expect(key('drawing-object-visibility-1'), findsOneWidget);
      await capture('search');
      await tap(key('drawing-object-visibility-1'));
      expect(lines()[0], same(original[0]));
      expect(lines()[1].hidden, isTrue);
      expect(tester.widget<TextField>(search).controller!.text,
          ar ? 'خَط متقاطع' : 'CrOsS LiNe');
      await tap(key('drawing-object-visibility-1'));
      expect(lines()[1].hidden, isFalse);
      final restoredVisibleCrossLine = lines()[1];
      await tap(key('drawing-object-filter-hidden'));
      expect(key('drawing-object-search-empty'), findsOneWidget);
      await tap(key('drawing-object-filter-shown'));
      expect(key('drawing-object-visibility-1'), findsOneWidget);
      expect(key('drawing-object-visibility-0'), findsNothing);
      expect(find.text(ar ? '1 من 2 رسومات' : '1 of 2 drawings'), findsOneWidget);
      await tap(key('drawing-object-filter-all'));
      await filter('xyz no such drawing');
      expect(key('drawing-object-search-empty'), findsOneWidget);
      await tap(key('drawing-object-clear-search'));
      expect(key('drawing-object-search-empty'), findsNothing);
      expect(key('drawing-object-visibility-0'), findsOneWidget);
      expect(key('drawing-object-visibility-1'), findsOneWidget);

      await tap(key('drawing-object-visibility-0'));
      expect((lines().first as dynamic).hidden, isTrue);
      expect(painter().selected, isNull);
      expect(
          tester
              .widget<PreviewAction>(key('drawing-object-select-0'))
              .onPressed,
          isNull);
      expect(find.text(ar ? 'مخفي' : 'Hidden'), findsOneWidget);
      await tap(key('drawing-object-filter-hidden'));
      expect(key('drawing-object-visibility-0'), findsOneWidget);
      expect(key('drawing-object-visibility-1'), findsNothing);
      await capture('filtered-hidden');
      await tap(key('drawing-object-filter-locked'));
      expect(key('drawing-object-search-empty'), findsOneWidget);
      await tap(key('drawing-object-filter-all'));
      await tap(key('drawing-object-lock-0'));
      expect(lines()[0].positionLocked, isTrue);
      expect(lines()[0].hidden, isTrue);
      expect(lines()[1].positionLocked, isFalse);
      await tap(key('drawing-object-filter-locked'));
      expect(key('drawing-object-lock-0'), findsOneWidget);
      expect(key('drawing-object-lock-1'), findsNothing);
      await capture('filtered-locked');
      await tap(key('drawing-object-lock-0'));
      expect(lines()[0].positionLocked, isFalse);
      expect(lines()[0].hidden, isTrue);
      expect(key('drawing-object-search-empty'), findsOneWidget);
      await tap(key('drawing-object-filter-all'));
      await capture('hidden');
      final scope = (symbol: 'BTCUSDT', timeframe: '5m');
      final raw = PineDrawingShelfCodec.encode(scope, lines(), times);
      final restored = PineDrawingShelfCodec.decode(scope, raw, times);
      expect((restored.first as dynamic).hidden, isTrue);
      expect((restored.last as dynamic).hidden, isFalse);

      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      await tester.pumpAndSettle();
      await at(const Offset(111, 204));
      expect(painter().selected, isNull,
          reason: 'hidden shapes cannot own a tap');
      final before = scrollBars;
      final finger = await tester.startGesture(
          tester.getTopLeft(key('object-plot')) + const Offset(100, 204));
      await finger.moveBy(const Offset(44, 0));
      await tester.pump();
      await finger.moveBy(const Offset(44, 0));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(scrollBars, greaterThan(before),
          reason: 'hidden body cannot consume a pan');
      expect(lines().first.first, original.first.first);
      await tap(
          find.byTooltip(ar ? 'إعادة ضبط عرض الشارت' : 'Reset chart view'));

      await manager();
      await tap(key('drawing-object-visibility-0'));
      await tap(key('drawing-object-select-0'));
      expect(find.text(ar ? 'عناصر الرسم' : 'Drawing objects'), findsNothing);
      expect(painter().selected, 0);
      expect((lines().first as dynamic).hidden, isFalse);

      await manager();
      await tap(key('drawing-object-delete-0'));
      await tap(key('drawing-object-cancel-delete'));
      expect(lines(), hasLength(2));
      await tap(key('drawing-object-delete-0'));
      await tap(key('drawing-object-confirm-delete'));
      expect(lines().single, same(restoredVisibleCrossLine));
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      await tester.pumpAndSettle();
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(
          lines().map((line) => line.kind), original.map((line) => line.kind));
      expect((lines().first as dynamic).hidden, isFalse);

      final baseline = lines().toList();
      await manager();
      await tap(key('drawing-object-select-0'));
      await manager();
      expect(
          tester.widget<PreviewAction>(key('drawing-object-back-0')).onPressed,
          isNull, reason: 'bottom layer cannot move down');
      expect(
          tester.widget<PreviewAction>(key('drawing-object-front-1')).onPressed,
          isNull, reason: 'top layer cannot move up');
      await tap(key('drawing-object-front-0'));
      expect(lines()[0], same(baseline[1]));
      expect(lines()[1], same(baseline[0]));
      expect(painter().selected, 1, reason: 'selection follows object identity');
      final layered = PineDrawingShelfCodec.decode(
          scope, PineDrawingShelfCodec.encode(scope, lines(), times), times);
      expect(layered.map((d) => d.kind), lines().map((d) => d.kind));
      await capture('front-layer');
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
      expect(lines()[0], same(baseline[0]));
      expect(lines()[1], same(baseline[1]));

      await manager();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      await filter(ar ? 'مستطيل' : 'rectangle');
      expect(key('drawing-object-visibility-0'), findsOneWidget);
      shown.value = 10;
      await tester.pumpAndSettle();
      expect(key('drawing-object-visibility-0'), findsNothing);
      expect(
          find.text(ar
              ? 'لا توجد رسومات للشموع المعروضة'
              : 'No drawings on revealed candles'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
