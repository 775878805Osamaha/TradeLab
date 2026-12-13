import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_market_table.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

Future<void> _capture(WidgetTester tester, String name) async {
  final folder = Platform.environment['TRADELAB_STAGE48_WATCHLIST_RENDER'];
  if (folder == null) return;
  final render = tester.renderObject<RenderRepaintBoundary>(keyed('witness'));
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(folder).createSync(recursive: true);
  File('$folder/$name.png').writeAsBytesSync(bytes!);
}

void main() {
  final baseline =
      Platform.environment['TRADELAB_STAGE48_EXPECT_BASELINE'] == '1';
  final font = Platform.environment['TRADELAB_STAGE48_WATCHLIST_FONT'];
  if (font != null) {
    setUpAll(() async {
      final loader = FontLoader('Stage48Evidence');
      loader.addFont(
          Future.value(ByteData.sublistView(File(font).readAsBytesSync())));
      await loader.load();
    });
  }
  for (final locale in const [Locale('ar'), Locale('en')]) {
    testWidgets(
        'narrow watchlist keeps symbol and directs only a unique venue match (${locale.languageCode})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(240, 620);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      final now = DateTime.now().millisecondsSinceEpoch;
      final picks = <String>[];
      final baseTheme = preview34Theme(Brightness.light);
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('witness'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: font == null
              ? baseTheme
              : baseTheme.copyWith(
                  textTheme:
                      baseTheme.textTheme.apply(fontFamily: 'Stage48Evidence'),
                ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.25),
            ),
            child: child!,
          ),
          home: Scaffold(
              body: Preview34Markets(
            watch: watch,
            quotes: {
              'BTCUSDT': PreviewMarketStat('BTCUSDT', 65432.15, 1.23, now),
              'ETHUSDT': PreviewMarketStat('ETHUSDT', 2201.09, -2.1, now),
            },
            refreshing: false,
            onRefresh: () {},
            onSelected: (symbol) =>
                picks.add('${symbol.code}:${symbol.source.name}'),
          )),
        ),
      ));
      await tester.pumpAndSettle();
      final ticker = keyed('market-BTCUSDT');
      final field = find.byType(TextField);
      final identity = tester.getRect(ticker);
      final price = tester.getRect(keyed('preview34-price-BTCUSDT'));
      final change = tester.getRect(keyed('preview34-change-BTCUSDT'));
      debugPrint('stage48 watchlist ${locale.languageCode}: BTCUSDT text '
          'width ${identity.width}; price/change share y=${price.top}/${change.top}');
      await _capture(tester, 'watchlist-${locale.languageCode}-240');
      if (baseline) {
        expect(identity.width, lessThan(8));
      } else {
        expect(identity.width, greaterThan(60));
        expect(price.top, greaterThan(identity.bottom));
        expect(price.top, closeTo(change.top, .01));
        expect(keyed('preview34-stacked-BTCUSDT'), findsOneWidget);
        expect(tester.getSize(keyed('preview34-favorite-BTCUSDT')),
            const Size(48, 48));
        expect(find.text('65432.15'), findsOneWidget);
        expect(find.text('+1.23%'), findsOneWidget);
        if (font != null) {
          for (final value in ['BTCUSDT', '65432.15', '+1.23%']) {
            final paragraph =
                tester.renderObject<RenderParagraph>(find.text(value));
            expect(paragraph.didExceedMaxLines, isFalse,
                reason: '$value should be legible in the stacked row');
          }
        }
        await tester.tap(keyed('preview34-market-column-change'));
        await tester.pumpAndSettle();
        expect(
            tester.getTopLeft(keyed('preview34-market-row-BTCUSDT')).dy,
            lessThan(
                tester.getTopLeft(keyed('preview34-market-row-ETHUSDT')).dy));
        await tester.tap(keyed('preview34-favorite-BTCUSDT'));
        await tester.pumpAndSettle();
        expect(watch.isFavorite('BTCUSDT'), isTrue);
      }
      Future<void> search(String raw) async {
        await tester.enterText(field, raw);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }

      await search('Binance:');
      await search('Binance:XAU/USD');
      expect(picks, isEmpty);
      await search('cTrader:XAU/USD');
      expect(picks, baseline ? <String>[] : ['XAUUSD:ctrader']);
      expect(tester.takeException(), isNull);
    });
  }
}
