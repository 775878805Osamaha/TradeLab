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

void main() {
  final fonts = Platform.environment['TRADELAB_TREND_SNAP_FONTS'];
  if (fonts != null) {
    setUpAll(() async {
      for (final (family, name) in [
        ('TrendSnapLatin','NotoSans-Regular.ttf'),
        ('TrendSnapArabic','NotoSansArabic-Regular.ttf'),
      ]) {
        final data = File('$fonts/$name').readAsBytesSync();
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets('Trend line 45° placement and endpoint undo at 240dp, ar=$ar', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(240, 660);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final symbols = ValueNotifier<TradeSymbol?>(null);
        addTearDown(symbols.dispose);
        const captureKey = ValueKey('trend-angle-evidence');
        final label = ar ? 'محاذاة خط الاتجاه ٤٥°' : 'Trend line 45° alignment';
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(ar ? 'ar' : 'en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: preview34Theme(
                ar ? Brightness.dark : Brightness.light,
                fontFamily: fonts == null ? null : ar ? 'TrendSnapArabic' : 'TrendSnapLatin',
                fontFamilyFallback: const ['TrendSnapLatin', 'TrendSnapArabic'],
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.25)),
                child: child!,
              ),
              home: Scaffold(
                body: Preview34ChartScreen(
                  active: true,
                  symbols: symbols,
                  onAccount: () {},
                  onImmersive: (_) {},
                  loadMarket: (symbol, interval) async => PreviewFixture(
                    ar ? 'شموع اختبار' : 'Synthetic candles',
                    'BINANCE:${symbol.code}',
                    interval,
                    [
                      for (var i = 0; i < 36; i++)
                        PineChartCandle(
                          TradeCandle(
                            101.0 + i % 9,
                            104.0 + i % 9,
                            100.0 + i % 9,
                            101.5 + i % 9,
                            sourceVolume: 15.0,
                          ),
                          1700000000000 + i * 300000,
                          1700000000000 + (i + 1) * 300000,
                        ),
                    ],
                    const [],
                    null,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final chart = find.byType(PineViewportGesturePane);
        final market = tester.widget<PineViewportGesturePane>(chart).candles;
        final rulers = find.byKey(const ValueKey('pine-witness-rulers'));
        final eye = find.byKey(const ValueKey('drawing-trend-angle-snap'));
        final trend = find.byWidgetPredicate(
          (candidate) =>
              candidate is CustomPaint &&
              candidate.painter.runtimeType.toString() == '_TrendPainter',
        );
        dynamic painter() => tester.widget<CustomPaint>(trend).painter;
        PineWitnessTrend line() =>
            (painter().lines as List<PineWitnessTrend>).single;
        PineWitnessDrawingProjection project() {
          final p = painter();
          return PineWitnessDrawingProjection.project(
            line(),
            p.times,
            p.viewport,
            p.scale,
            p.plot,
          )!;
        }

        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        Future<void> local(Offset offset) async {
          await tester.tapAt(tester.getTopLeft(rulers) + offset);
          await tester.pumpAndSettle(const Duration(milliseconds: 350));
        }

        final tools = find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools');
        await tap(tools);
        await tap(find.text(ar ? 'خط الاتجاه' : 'Trend line'));
        expect(eye.hitTestable(), findsOneWidget);
        expect(tester.getSize(eye).shortestSide, greaterThanOrEqualTo(44));
        expect(find.bySemanticsLabel(label), findsOneWidget);
        await tap(eye);
        expect(tester.widget<PreviewAction>(eye).selected, isTrue);

        await local(const Offset(39, 300));
        await local(const Offset(97, 219));
        final first = line();
        final created = project();
        expect((created.last.dx - created.first.dx).abs(), greaterThan(25));
        expect(
          (created.last.dy - created.first.dy).abs(),
          closeTo((created.last.dx - created.first.dx).abs(), 1e-6),
        );

        await tap(tools);
        await tap(find.text(ar ? 'إلغاء وضع الرسم' : 'Cancel drawing placement'));
        await local((created.first + created.last) / 2);
        expect(eye.hitTestable(), findsOneWidget);
        final drag = await tester.startGesture(
          tester.getTopLeft(rulers) + created.last,
        );
        await drag.moveBy(const Offset(-4, 16));
        await tester.pump(const Duration(milliseconds: 30));
        await drag.moveTo(
          tester.getTopLeft(rulers) + created.first + const Offset(76, 98),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await drag.up();
        await tester.pumpAndSettle();
        expect(line().first, first.first);
        expect(line().last, isNot(first.last));
        final edited = project();
        expect(
          edited.last.dy - edited.first.dy,
          closeTo((edited.last.dx - edited.first.dx).abs(), 1e-6),
        );
        expect(
          tester.widget<PineViewportGesturePane>(chart).candles,
          same(market),
        );
        expect(tester.takeException(), isNull);

        final output = Platform.environment['TRADELAB_TREND_SNAP_EVIDENCE'];
        if (output != null) {
          final surface = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(captureKey),
          );
          final bytes = await tester.runAsync(() async {
            final image = await surface.toImage();
            try {
              return (await image.toByteData(format: ui.ImageByteFormat.png))!
                  .buffer
                  .asUint8List();
            } finally {
              image.dispose();
            }
          });
          File('$output/trend-45-${ar ? 'ar' : 'en'}-Linux.png')
              .writeAsBytesSync(bytes!);
        }
        await tap(find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing'));
        expect(line().sameAnchorsAndStyle(first), isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }
}
