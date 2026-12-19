import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/preview_spot_catalog.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_session.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Finder id(String value) => find.byKey(Key(value));

void main() {
  final path = Platform.environment['TRADELAB_VERIFIED_MARKET_CAPTURE'];
  final render = Platform.environment['TRADELAB_VERIFIED_MARKET_RENDER'];

  for (final language in ['ar', 'en']) {
    testWidgets(
        'genuine Binance capture: search → favorite → quote → chart ($language)',
        (t) async {
      final record =
          jsonDecode(File(path!).readAsStringSync()) as Map<String, dynamic>;
      expect(record['format'], 1);
      expect(record['origin'], 'https://data-api.binance.vision');
      final symbol = record['symbol'] as String;
      final timestamp = record['captured_ms'] as int;
      final now = DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true);
      final historyNow = DateTime.fromMillisecondsSinceEpoch(
          (record['history_captured_ms'] as int?) ?? timestamp,
          isUtc: true);

      final catalogWire = (record['catalog'] as Map)['body'];
      final quoteWire =
          (record['quote'] as Map)['body'] as Map<String, dynamic>;
      final kline = record['klines'] as Map;
      final list = PreviewSpotCatalog.decode(
        Uint8List.fromList(utf8.encode(jsonEncode(catalogWire))),
      );
      final choice = list.singleWhere((s) => s.code == symbol);
      final quote = PreviewMarketStat.decode(symbol, quoteWire, timestamp,
          admission: choice);
      expect(quote.rollingWindow, isNotNull);
      expect(quote.book, isNotNull);
      var deliveredCandles = 0;
      final api = Preview34ClosedCandles(
          clock: () => historyNow,
          client: MockClient((request) async {
            expect(request.method, 'GET');
            expect(request.url.host, 'data-api.binance.vision');
            expect(request.url.path, '/api/v3/klines');
            expect(request.url.queryParameters['symbol'], symbol);
            expect(request.url.queryParameters['interval'], '5m');
            expect(request.url.queryParameters['endTime'],
                '${(record['boundary_ms'] as int) - 1}');
            return http.Response(jsonEncode(kline['body']), 200,
                headers: {'date': kline['date'] as String});
          }));
      addTearDown(api.close);
      final verifiedHistory = (await t.runAsync(
        () => preview34LoadMarket(choice, '5m', api),
      ))!;
      expect(verifiedHistory.previewCandles.length, preview34ClosedCandleLimit);

      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 960);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const captureKey = Key('verified-spot-journey-render');
      if (render != null) {
        for (final (name, file) in [
          ('JourneyArabic', Platform.environment['QUANT_AR_FONT']!),
          ('JourneyLatin', Platform.environment['QUANT_EN_FONT']!),
          ('MaterialIcons', Platform.environment['QUANT_ICON_FONT']!),
          ('Roboto', Platform.environment['QUANT_EN_FONT']!),
          ('sans-serif', Platform.environment['QUANT_EN_FONT']!),
          ('monospace', Platform.environment['QUANT_EN_FONT']!),
          ('Noto Sans Arabic', Platform.environment['QUANT_AR_FONT']!),
        ]) {
          final raw = File(file).readAsBytesSync();
          await (FontLoader(name)
                ..addFont(Future.value(ByteData.sublistView(raw))))
              .load();
        }
      }
      Future<void> capture(String step) async {
        if (render == null) return;
        final root =
            t.renderObject<RenderRepaintBoundary>(find.byKey(captureKey));
        await t.runAsync(() async {
          final shot = await root.toImage();
          try {
            final raw =
                (await shot.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/$language-$step.png').writeAsBytesSync(
                raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes));
          } finally {
            shot.dispose();
          }
        });
      }

      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      final ar = language == 'ar';
      await t.pumpWidget(RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(language),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
            ar ? Brightness.dark : Brightness.light,
            fontFamily: render == null
                ? null
                : ar
                    ? 'JourneyArabic'
                    : 'JourneyLatin',
            fontFamilyFallback:
                render == null ? null : const ['JourneyLatin', 'JourneyArabic'],
          ),
          home: Preview34Shell(
            dark: ar,
            onDark: (_) {},
            locale: Locale(language),
            onLocale: (_) {},
            marketClock: () => now,
            marketRefreshEnabled: true,
            spotCatalogLoader: () async => list,
            statsLoader: (code) async {
              if (code != symbol)
                throw const PreviewSpotFailure(PreviewSpotFailureKind.invalid);
              return quote;
            },
            marketLoader: (admitted, frame) async {
              expect(admitted.code, symbol);
              expect(frame, '5m');
              deliveredCandles = verifiedHistory.previewCandles.length;
              return verifiedHistory;
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      await tap(id('preview34-tab-3'));
      final search = find.descendant(
          of: id('preview34-markets-browse'), matching: find.byType(TextField));
      await t.enterText(search, 'BINANCE:$symbol');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      expect(id('preview34-markets-row-$symbol'), findsOneWidget);
      expect(t.widget<Text>(id('preview34-markets-price-$symbol')).data,
          quote.compactLast);
      await capture('search-price');
      await tap(id('preview34-markets-watchlists-$symbol'));
      await tap(id('preview34-markets-watchlist-edit-0'));
      await tap(id('preview34-market-category-favorites'));
      expect(id('preview34-markets-row-$symbol'), findsOneWidget);
      await capture('favorite-price');
      await tap(id('preview34-tab-0'));
      await tap(id('preview34-market-favorites-filter'));
      final watchSearch = find.descendant(
        of: id('preview34-market-search-slot'),
        matching: find.byType(TextField),
      );
      await t.enterText(watchSearch, 'BINANCE:$symbol');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      final watchRow = id('preview34-market-row-$symbol');
      expect(watchRow, findsOneWidget);
      await capture('watchlist');
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      await tap(watchRow);
      expect(t.widget<PreviewAction>(id('preview34-symbol')).label, symbol);
      expect(deliveredCandles, preview34ClosedCandleLimit);
      expect(t.takeException(), isNull);
      await capture('chart');
      await t.pumpWidget(const SizedBox.shrink());
    }, skip: path == null);
  }
}
