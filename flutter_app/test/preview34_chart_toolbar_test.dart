import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

PreviewFixture _fixture(TradeSymbol symbol, String interval) => PreviewFixture(
  'Synthetic layout fixture',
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
  final output = Platform.environment['TRADELAB_STAGE45_CHART_RENDER'];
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
  for (final locale in const [Locale('en'), Locale('ar')]) {
    for (final width in const [320.0, 240.0]) {
      testWidgets(
        'Preview 34 chart actions remain visible at $width dp (${locale.languageCode})',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 650);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final symbols = ValueNotifier<TradeSymbol?>(null);
          addTearDown(symbols.dispose);
          var immersive = false;
          const renderKey = Key('toolbar-evidence');
          await tester.pumpWidget(
            RepaintBoundary(
              key: renderKey,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: locale,
                supportedLocales: const [Locale('en'), Locale('ar')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.8)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Preview34ChartScreen(
                    active: true,
                    symbols: symbols,
                    onAccount: () {},
                    onImmersive: (value) => immersive = value,
                    loadMarket: (symbol, interval) async =>
                        _fixture(symbol, interval),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _capture(
            tester,
            find.byKey(renderKey),
            'chart-${width.toInt()}-${locale.languageCode}',
          );
          if (width == 240.0 &&
              Platform.environment['TRADELAB_STAGE45_EXPECT_BASELINE'] == '1') {
            // An explicit evidence-only control, never used by normal CI.
            // Assert the known inaccessible region instead of blessing the
            // new layout on baseline code.
            final more = tester.getRect(
              find.byKey(const Key('preview34-chart-more')),
            );
            expect(
              find.byKey(const Key('preview34-chart-toolbar-compact')),
              findsNothing,
            );
            expect(more.left < 0 || more.right > width, isTrue);
            expect(tester.takeException(), isNull);
            return;
          }
          final bounds = <Rect>[];
          for (final control in [
            'symbol',
            'interval',
            'pine',
            'replay',
            'fullscreen',
            'chart-more',
          ]) {
            final frame = tester.getRect(find.byKey(Key('preview34-$control')));
            expect(frame.left, greaterThanOrEqualTo(0));
            expect(frame.right, lessThanOrEqualTo(width));
            expect(frame.width, greaterThanOrEqualTo(44));
            expect(frame.height, greaterThanOrEqualTo(44));
            bounds.add(frame);
          }
          final compact = find.byKey(
            const Key('preview34-chart-toolbar-compact'),
          );
          if (width == 240.0) expect(compact, findsOneWidget);
          if (compact.evaluate().isEmpty) {
            expect(
              bounds.every((rect) => rect.top == bounds.first.top),
              isTrue,
            );
          } else {
            expect(
              find.byKey(const Key('preview34-chart-toolbar-compact')),
              findsOneWidget,
            );
            expect(bounds[0].top, bounds[1].top);
            expect(
              bounds.skip(2).every((rect) => rect.top == bounds[2].top),
              isTrue,
            );
            expect(bounds[2].top, greaterThanOrEqualTo(bounds[0].bottom));
          }
          for (var i = 0; i < bounds.length; i++) {
            expect(bounds.skip(i + 1).any(bounds[i].overlaps), isFalse);
          }
          await tester.tap(find.byKey(const Key('preview34-fullscreen')));
          await tester.pump();
          expect(immersive, isTrue);
          await tester.tap(find.byKey(const Key('preview34-chart-more')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('preview34-chart-display-section')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('preview34-chart-analysis-section')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('preview34-chart-type-row')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
