import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_markets_browse.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Finder key(String id) => find.byKey(ValueKey(id));
const codes = [
  'BTCUSDT',
  'ETHUSDT',
  'SOLUSDT',
  'ADAUSDT',
  'LINKUSDT',
  'AVAXUSDT'
];
const now = 1766179200000;

void main() {
  for (final lang in ['ar', 'en']) {
    testWidgets(
        '$lang compact markets show six instruments with verified quotes',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final good = [
        for (final code in codes)
          TradeSymbol(code, code, InstrumentKind.crypto, TradeSource.binance,
              spotCatalogAdmitted: true),
      ];
      final quotes = <String, PreviewMarketStat>{};
      for (final (i, symbol) in good.indexed) {
        if (i == 5)
          break; // An unquoted admitted symbol must not show a fake zero.
        final value = i == 0 ? 70945.87 : 82.5 + i * 4.5;
        quotes[symbol.code] = PreviewMarketStat.decode(
            symbol.code,
            {
              'symbol': symbol.code,
              'lastPrice': value.toString(),
              'priceChangePercent': i.isEven ? '2.25' : '-1.25',
              'openPrice': value.toString(),
              'highPrice': (value + 1).toString(),
              'lowPrice': (value - 1).toString(),
              'volume': '10',
              'quoteVolume': (value * 10).toStringAsFixed(1),
              'openTime': now - 86400000,
              'closeTime': now,
              'count': 20,
            },
            now,
            admission: symbol);
      }
      final watch = WatchlistController();
      watch.replaceSpotCatalog(good);
      addTearDown(watch.dispose);
      final opened = <TradeSymbol>[];
      final path = Platform.environment['TRADELAB_COMPACT_MARKETS_RENDER'];
      final border = GlobalKey();
      if (path != null) {
        await tester.runAsync(() async {
          for (final (name, file) in [
            ('DenseLatin', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
            (
              'DenseArabic',
              '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf'
            ),
          ]) {
            await (FontLoader(name)
                  ..addFont(Future.value(
                      ByteData.sublistView(File(file).readAsBytesSync()))))
                .load();
          }
        });
      }

      Widget screen(double scale) => RepaintBoundary(
            key: border,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(lang),
              supportedLocales: const [Locale('en'), Locale('ar')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: preview34Theme(
                  lang == 'ar' ? Brightness.dark : Brightness.light,
                  fontFamily: path == null
                      ? null
                      : lang == 'ar'
                          ? 'DenseArabic'
                          : 'DenseLatin',
                  fontFamilyFallback:
                      path == null ? null : ['DenseLatin', 'DenseArabic']),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Preview34MarketsBrowse(
                  quotes: quotes,
                  refreshing: false,
                  onRefresh: () {},
                  onChart: opened.add,
                  watch: watch,
                  spotCatalog: good,
                  catalogStatus: PreviewSpotCatalogStatus.ready,
                  showSpotHealth: true,
                  clock: () =>
                      DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
                ),
              ),
            ),
          );
      await tester.pumpWidget(screen(1));
      await tester.pumpAndSettle();
      expect(
        codes.where((code) => key('preview34-markets-chart-$code')
            .hitTestable()
            .evaluate()
            .isNotEmpty),
        hasLength(codes.length),
      );
      final chart = key('preview34-markets-chart-SOLUSDT');
      expect(tester.getSize(chart).height, greaterThanOrEqualTo(44));
      expect(tester.widget<Text>(key('preview34-markets-price-SOLUSDT')).data,
          '91.5');
      expect(
          tester.widget<Text>(key('preview34-markets-turnover-SOLUSDT')).data,
          '915.0');
      expect(tester.widget<Text>(key('preview34-markets-time-SOLUSDT')).data,
          '2025-12-19 21:20:00 UTC');
      expect(key('preview34-markets-price-AVAXUSDT'), findsNothing);
      expect(key('preview34-markets-unavailable-AVAXUSDT'), findsOneWidget);
      expect(key('preview34-markets-details-SOLUSDT').hitTestable(),
          findsOneWidget);
      expect(key('preview34-markets-watchlists-SOLUSDT').hitTestable(),
          findsOneWidget);
      await tester.tap(chart);
      expect(opened.single, same(good[2]));

      if (path != null) {
        await tester.runAsync(() async {
          final surface = border.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await surface.toImage();
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$path/markets-$lang.png').writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      await tester.pumpWidget(screen(2));
      await tester.pumpAndSettle();
      expect(key('preview34-compact-market-BTCUSDT'), findsNothing);
      expect(key('preview34-markets-chart-BTCUSDT'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
