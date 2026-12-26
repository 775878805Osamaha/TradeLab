import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

import 'preview34_chart_journey_test.dart' show syntheticChartFixture;

// FontLoader aliases survive widget disposal. Give the chart capture its own
// test process so the axis font cannot change other journeys' tap geometry.
void main() {
  final env = Platform.environment;
  for (final lang in ['ar', 'en']) {
    testWidgets('scrub limits visible candles before release and retires on symbol change ($lang)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 840);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final output = env['TRADELAB_SCRUB_RENDER'];
      if (output != null) {
        await tester.runAsync(() async {
          // The price axis uses sans-serif directly, outside the Material theme.
          final latin = File(env['SCRUB_EN_FONT']!).readAsBytesSync();
          final arabic = File(env['SCRUB_AR_FONT']!).readAsBytesSync();
          for (final family in ['ReplayLatin$lang', 'sans-serif', 'Roboto', 'monospace']) {
            await (FontLoader(family)
                ..addFont(Future.value(ByteData.sublistView(latin)))).load();
          }
          await (FontLoader('ReplayArabic$lang')
              ..addFont(Future.value(ByteData.sublistView(arabic)))).load();
        });
      }
      const frame = Key('scrub-frame');
      await tester.pumpWidget(RepaintBoundary(key: frame, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(brightness: lang == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: output == null ? null : 'ReplayLatin$lang',
            fontFamilyFallback: output == null ? null : ['ReplayArabic$lang']),
        home: Scaffold(body: Preview34ChartScreen(
          active: true, symbols: symbols, onAccount: () {}, onImmersive: (_) {},
          openPine: () async => throw StateError('price only'),
          loadMarket: (symbol, interval) async => syntheticChartFixture(symbol, interval, count: 256),
        )),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preview34-replay')));
      await tester.pumpAndSettle();
      final timeline = find.byKey(const Key('preview34-replay-slider'));
      final old = tester.widget<Slider>(timeline);
      final rect = tester.getRect(timeline);
      final finger = await tester.startGesture(rect.centerLeft + Offset(rect.width * .24, 0));
      await tester.pump();
      await finger.moveTo(rect.centerLeft + Offset(rect.width * .13, 0));
      await tester.pump(const Duration(milliseconds: 250));
      final limit = tester.widget<Slider>(timeline).value.round();
      expect(limit, inInclusiveRange(1, 59));
      PineWorkspaceChart plot() => tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      expect(plot().playback, isNull);
      expect(plot().historicalCandles, hasLength(limit));
      expect(find.text('$limit/256'), findsOneWidget);
      if (output != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$output/scrub-$lang.png').writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(plot().playback?.cursor, limit);
      symbols.value = tradeSymbols.firstWhere((symbol) => symbol.code == 'ETHUSDT');
      await tester.pumpAndSettle();
      old.onChanged!(2);
      old.onChangeEnd!(2);
      await tester.pumpAndSettle();
      expect(plot().fullWitnessLabel, contains('ETHUSDT'));
      // Symbol changes preserve the last closed instant, never the old lane.
      expect(plot().playback?.cursor, limit);
      expect(plot().playback!.frame['time_close'], plot().supplied[limit-1].closeUtcMs);
      expect(timeline, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
