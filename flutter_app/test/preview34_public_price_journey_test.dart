import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

Finder key(String value) => find.byKey(Key(value));

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets(
        '$language direct Markets refresh keeps verified prices and opens Chart',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(410, 860);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final pending = <(String, Completer<PreviewMarketStat>)>[];
      final opened = <TradeSymbol>[];
      final capture = Platform.environment['TRADELAB_LIVE_JOURNEY_RENDER'];
      final frameKey = GlobalKey();
      const arabicFont = 'JourneyArabic';
      const latinFont = 'JourneyLatin';
      if (capture != null) {
        await tester.runAsync(() async {
          for (final (name, file) in [
            (
              arabicFont,
              '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf'
            ),
            (latinFont, '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
            ('MaterialIcons', Platform.environment['TRADELAB_JOURNEY_ICONS']!),
          ]) {
            final loader = FontLoader(name)
              ..addFont(Future.value(
                  ByteData.sublistView(File(file).readAsBytesSync())));
            await loader.load();
          }
        });
      }
      Future<void> record(String step) async {
        if (capture == null) return;
        await tester.runAsync(() async {
          final boundary = frameKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage();
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/$language-$step.png').writeAsBytesSync(data.buffer
                .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await tester.pumpWidget(RepaintBoundary(
          key: frameKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(Brightness.light,
                fontFamily: capture == null
                    ? null
                    : language == 'ar'
                        ? arabicFont
                        : latinFont,
                fontFamilyFallback:
                    capture == null ? null : const [latinFont, arabicFont]),
            home: Preview34Shell(
              dark: false,
              onDark: (_) {},
              locale: Locale(language),
              onLocale: (_) {},
              marketRefreshEnabled: true,
              statsLoader: (symbol) {
                final next = Completer<PreviewMarketStat>();
                pending.add((symbol, next));
                return next.future;
              },
              marketLoader: (symbol, frame) async {
                opened.add(symbol);
                return PreviewFixture(
                    '',
                    'BINANCE:${symbol.code}',
                    '5',
                    [
                      for (var i = 0; i < 20; i++)
                        PineChartCandle(
                            const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                            1764547200000 + i * 300000,
                            1764547200000 + (i + 1) * 300000)
                    ],
                    const [],
                    null);
              },
            ),
          )));
      await tester.pumpAndSettle();
      expect(pending, isEmpty, reason: 'Invisible tab does not request quotes');
      await tester.tap(key('preview34-tab-3'));
      await tester.pumpAndSettle();
      expect(pending.map((e) => e.$1), ['BTCUSDT', 'ETHUSDT']);
      final eth = key('preview34-markets-price-ETHUSDT');
      expect(eth, findsNothing);
      final now = DateTime.now().millisecondsSinceEpoch;
      pending[0].$2.complete(PreviewMarketStat('BTCUSDT', 123.45, -1.25, now));
      pending[1].$2.complete(PreviewMarketStat('ETHUSDT', 67.89, 2.5, now));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(eth).data, '67.89');
      await record('prices');
      await tester.pump(const Duration(seconds: 31));
      expect(pending.length, 4);
      expect(tester.widget<Text>(eth).data, '67.89',
          reason: 'Keep still-fresh quote during refresh');
      pending[2].$2.completeError(
          const PreviewSpotFailure(PreviewSpotFailureKind.access));
      pending[3].$2.completeError(
          const PreviewSpotFailure(PreviewSpotFailureKind.access));
      await tester.pumpAndSettle();
      expect(
          tester.widget<Text>(key('preview34-spot-health')).data,
          contains(
              language == 'ar' ? 'لا يسمح بالوصول' : 'did not allow access'));
      await record('unavailable');
      await tester.pump(const Duration(seconds: 31));
      expect(pending.length, 4, reason: 'Never auto-retry provider refusal');
      final chart = key('preview34-markets-chart-ETHUSDT');
      await tester.ensureVisible(chart);
      await tester.tap(chart);
      await tester.pumpAndSettle();
      expect(opened.last.code, 'ETHUSDT');
      expect(opened.last.source, TradeSource.binance);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
