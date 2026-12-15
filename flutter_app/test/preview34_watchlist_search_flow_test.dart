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

Finder key(String value) => find.byKey(ValueKey(value));

Future<void> capture(WidgetTester tester, String file) async {
  final folder = Platform.environment['TRADELAB_WATCH_SEARCH_RENDER'];
  if (folder == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(key('capture'));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('$folder/$file.png').writeAsBytesSync(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } finally {
      image.dispose();
    }
  });
}

void main() {
  final witnessBaseline =
      Platform.environment['TRADELAB_WATCH_SEARCH_CAPTURE_BASELINE'] == '1';
  setUpAll(() async {
    final fonts = Platform.environment['TRADELAB_WATCH_SEARCH_FONT_DIR'];
    for (final (name, file) in [
      ('WatchWitnessLatin', 'TradeLabWitnessSans-Regular.ttf'),
      ('WatchWitnessArabic', 'TradeLabWitnessArabic-Regular.ttf'),
    ]) {
      final loader = FontLoader(name)
        ..addFont(Future.value(ByteData.sublistView(
          File(fonts == null
              ? 'test/fixtures/fonts/$file'
              : '$fonts/${name == 'WatchWitnessArabic' ? 'NotoSansArabic-Regular.ttf' : 'NotoSans-Regular.ttf'}')
              .readAsBytesSync(),
        )));
      await loader.load();
    }
  });

  for (final code in ['en', 'ar']) {
    for (final brightness in Brightness.values) {
      final id = '$code-${brightness.name}';
      testWidgets('Watchlist scoped-search recovery and routing: $id',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 620);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final watch = WatchlistController();
        addTearDown(watch.dispose);
        for (final symbol in watch.visible().toList()) {
          if (watch.isFavorite(symbol.code)) watch.toggleFavorite(symbol.code);
        }
        watch.toggleFavorite('ETHUSDT');
        var refreshes = 0;
        final picks = <String>[];
        final theme = preview34Theme(brightness);
        final now = DateTime.now().millisecondsSinceEpoch;
        await tester.pumpWidget(RepaintBoundary(
          key: const Key('capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(code),
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(
                fontFamily: code == 'ar' ? 'WatchWitnessArabic' : 'WatchWitnessLatin',
                fontFamilyFallback: const ['WatchWitnessLatin', 'WatchWitnessArabic'],
              ),
            ),
            home: Scaffold(
              body: Preview34Markets(
                watch: watch,
                quotes: {
                  'BTCUSDT': PreviewMarketStat('BTCUSDT', 65432.15, 1.23, now),
                  'ETHUSDT': PreviewMarketStat('ETHUSDT', 2201.09, -2.1, now),
                },
                refreshing: false,
                onRefresh: () => refreshes++,
                onSelected: (symbol) => picks.add(symbol.code),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(key('preview34-market-favorites-filter'));
        await tester.enterText(find.byType(TextField), 'BTCUSDT');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(key('market-BTCUSDT'), findsNothing);
        await capture(tester, '$id-filtered');
        await tester.tap(key('preview34-market-clear-filters'));
        await tester.pumpAndSettle();
        final search = tester.widget<TextField>(find.byType(TextField));
        final query = search.controller?.text;
        if (witnessBaseline) {
          expect(query, isEmpty);
          await capture(tester, '$id-recovered');
          return;
        }
        await capture(tester, '$id-recovered');
        expect(query, 'BTCUSDT', reason: 'broader search preserves the ticker');
        expect(key('preview34-market-search-count'), findsOneWidget);
        expect(key('market-BTCUSDT'), findsOneWidget);
        expect(key('market-ETHUSDT'), findsNothing);
        await tester.tap(key('market-BTCUSDT'));
        expect(picks, ['BTCUSDT']);

        tester.view.physicalSize = const Size(360, 208);
        await tester.pumpAndSettle();
        await tester.tap(key('preview34-market-compact-controls'));
        await tester.pumpAndSettle();
        await tester.tap(key('preview34-market-compact-refresh'));
        await tester.pumpAndSettle();
        expect(refreshes, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
