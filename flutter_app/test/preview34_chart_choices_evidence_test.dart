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
  final output = Platform.environment['TRADELAB_STAGE49_CHART_RENDER'];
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
  for (final mode in const [Locale('en'), Locale('ar')]) {
    testWidgets('Chart interval and price display choices at 320dp (${mode.languageCode})', (tester) async {
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final isBaseline = Platform.environment['TRADELAB_STAGE49_BASELINE'] == '1';
      final fontPath = Platform.environment['TRADELAB_STAGE49_VISUAL_FONT'];
      if (fontPath != null) {
        final font = FontLoader('Stage49Witness')
          ..addFont(Future.value(ByteData.sublistView(File(fontPath).readAsBytesSync())));
        await font.load();
      }
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final requests = <String>[];
      final key = const Key('visual');
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: mode,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(
            brightness: mode.languageCode == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: fontPath == null ? null : 'Stage49Witness',
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.35)),
            child: child!,
          ),
          home: Scaffold(body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onAccount: () {},
            onImmersive: (_) {},
            loadMarket: (symbol, interval) async {
              requests.add(interval);
              return _fixture(symbol, interval);
            },
          )),
        ),
      ));
      await tester.pumpAndSettle();
      final intervalButton = find.byKey(const Key('preview34-interval'));
      await tester.tap(intervalButton);
      await tester.pumpAndSettle();
      final label = 'interval-${mode.languageCode}';
      await _capture(tester, find.byKey(key), label);
      final daily = isBaseline
          ? find.text('1D')
          : find.byKey(const Key('preview34-interval-option-1D'));
      final viewport = tester.getRect(find.byKey(const Key('preview34-panel-frame')));
      final before = tester.getRect(daily);
      print('STAGE49 $label daily_bottom=${before.bottom} viewport_bottom=${viewport.bottom}');
      if (isBaseline) {
        expect(before.bottom, greaterThan(viewport.bottom));
        await tester.ensureVisible(daily);
        await tester.pumpAndSettle();
      } else {
        expect(before.bottom, lessThanOrEqualTo(viewport.bottom));
        final options = find.byKey(const Key('preview34-interval-groups'));
        expect(options, findsOneWidget);
        expect(tester.getSize(daily).shortestSide, greaterThanOrEqualTo(48));
      }
      await tester.tap(daily);
      await tester.pumpAndSettle();
      expect(requests.last, '1D');
      await tester.tap(find.byKey(const Key('preview34-chart-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preview34-chart-type-row')));
      await tester.pumpAndSettle();
      await _capture(tester, find.byKey(key), 'price-display-${mode.languageCode}');
      final line = find.byKey(const Key('preview34-type-line'));
      await tester.tap(line);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preview34-chart-more')));
      await tester.pumpAndSettle();
      expect(find.text(mode.languageCode == 'ar' ? 'خط الإغلاق' : 'Close line'), findsOneWidget);
      // Drain the font/route relayout frame before the harness resets
      // the surface. This also checks disposal of the open panel.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
