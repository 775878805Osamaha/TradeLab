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

Finder byKey(String key) => find.byKey(ValueKey(key));

void main() {
  final fonts = Platform.environment['TRADELAB_APPEARANCE_FONT_DIR'];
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
  for (final language in ['en', 'ar']) {
    testWidgets(
        'bilingual drawing style is atomic, fill and note are real: $language',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 690);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final semantics = tester.ensureSemantics();
      try {
        final ar = language == 'ar';
        final note = ar ? 'منطقة مراقبة' : 'Watch zone';
        final theme = preview34Theme(ar ? Brightness.dark : Brightness.light);
        final times = List.generate(75, (i) => i * 60000);
        await tester.pumpWidget(RepaintBoundary(
          key: const Key('appearance-capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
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
              revealedOpenUtcMs: times,
              witnessStyle: const PineViewportWitnessStyle(
                  editDrawings: true, reserveCompactLegend: true),
              candles: List.filled(75, const TradeCandle(110, 160, 90, 120)),
              plot: (_, __, ___) =>
                  const SizedBox.expand(key: Key('appearance-plot')),
            )),
          ),
        ));
        await tester.pumpAndSettle();
        Future<void> capture(String state) async {
          final folder = Platform.environment['TRADELAB_APPEARANCE_RENDER'];
          if (folder == null) return;
          final boundary = tester
              .renderObject<RenderRepaintBoundary>(byKey('appearance-capture'));
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final bytes =
                  (await image.toByteData(format: ui.ImageByteFormat.png))!;
              File('$folder/$language-$state.png').writeAsBytesSync(bytes.buffer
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

        Future<void> at(Offset where) async {
          await tester
              .tapAt(tester.getTopLeft(byKey('appearance-plot')) + where);
          await tester.pumpAndSettle(const Duration(milliseconds: 350));
        }

        dynamic painter() => tester
            .widget<CustomPaint>(find.byWidgetPredicate((w) =>
                w is CustomPaint &&
                w.painter.runtimeType.toString() == '_TrendPainter'))
            .painter;
        PineWitnessTrend current() =>
            (painter().lines as List<PineWitnessTrend>).single;
        Future<void> style() async {
          await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
          await tap(byKey('drawing-open-appearance'));
        }

        await tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
        await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
        await at(const Offset(78, 132));
        await at(const Offset(229, 284));
        await at(const Offset(145, 203));
        expect(painter().selected, 0);
        final original = current();
        await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
        await capture('style');
        await tap(byKey('drawing-open-appearance'));
        await tap(byKey('drawing-appearance-width-3'));
        await tap(byKey('drawing-appearance-color-2'));
        await tap(byKey('drawing-appearance-pattern-dashed'));
        await tap(byKey('drawing-appearance-fill-none'));
        await tester.enterText(byKey('drawing-appearance-note'), note);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await capture('editor');
        await tap(byKey('drawing-appearance-cancel'));
        expect(current(), same(original));

        await style();
        await tap(byKey('drawing-appearance-width-3'));
        await tap(byKey('drawing-appearance-color-2'));
        await tap(byKey('drawing-appearance-pattern-dashed'));
        await tap(byKey('drawing-appearance-fill-none'));
        await tester.enterText(byKey('drawing-appearance-note'), note);
        await tap(byKey('drawing-appearance-apply'));
        final updated = current();
        expect(updated.strokeWidth, 3);
        expect(updated.palette, 2);
        expect(updated.pattern.name, 'dashed');
        expect(((updated as dynamic).fill as Enum).name, 'none');
        expect((updated as dynamic).note, note);
        final scope = (symbol: 'BTCUSDT', timeframe: '5m');
        final stored = PineDrawingShelfCodec.encode(scope, [updated], times);
        final restored =
            PineDrawingShelfCodec.decode(scope, stored, times).single;
        expect((restored as dynamic).note, note);
        expect(((restored as dynamic).fill as Enum).name, 'none');
        final old = PineDrawingShelfCodec.decode(scope,
                PineDrawingShelfCodec.encode(scope, [original], times), times)
            .single;
        expect((old as dynamic).note, isEmpty);
        expect(((old as dynamic).fill as Enum).name, 'original');
        expect(find.semantics.byLabel(note), findsOneWidget);
        await capture('applied');

        await at(const Offset(145, 202));
        expect(painter().selected, isNull,
            reason: 'unfilled interior does not own taps');
        expect(find.semantics.byLabel(note), findsNothing);
        await at(const Offset(145, 132));
        expect(painter().selected, 0, reason: 'outline remains selectable');
        await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
        expect(current(), same(original),
            reason: 'all properties are one undo');
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }
}
