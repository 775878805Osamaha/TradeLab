import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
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

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale saved scope follows exact Watchlist → Chart → Watchlist',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 620);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({
        'tradelab-preview34-watchlist-v1': jsonEncode({
          'version': 1,
          'favorites': ['ETHUSDT'],
          'collections': [
            {
              'id': 1,
              'name': 'Scoped Lab',
              'symbols': ['EURUSD', 'ETHUSDT']
            }
          ],
          'activeCollection': 1,
          'nextCollectionId': 2,
        }),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final chartLoads = <(TradeSource, String)>[];
      await tester.pumpWidget(RepaintBoundary(
        key: const Key('capture'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
              locale == 'ar' ? Brightness.dark : Brightness.light,
              fontFamily:
                  locale == 'ar' ? 'WatchWitnessArabic' : 'WatchWitnessLatin',
              fontFamilyFallback: const [
                'WatchWitnessLatin',
                'WatchWitnessArabic'
              ]),
          home: Preview34Shell(
            dark: locale == 'ar',
            onDark: (_) {},
            locale: Locale(locale),
            onLocale: (_) {},
            statsLoader: (_) async => throw StateError('No quote in this test'),
            marketLoader: (symbol, frame) async {
              chartLoads.add((symbol.source, symbol.code));
              return PreviewFixture(
                  '',
                  'BINANCE:${symbol.code}',
                  '5',
                  [
                    for (var i = 0; i < 24; i++)
                      PineChartCandle(
                          const TradeCandle(10, 10, 10, 10, sourceVolume: 1),
                          i * 300000,
                          (i + 1) * 300000)
                  ],
                  const [],
                  null);
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> click(String target) async {
        await tester.ensureVisible(key(target));
        await tester.tap(key(target));
        await tester.pumpAndSettle();
      }

      final input = find.byType(TextField);
      await click('preview34-tab-0');
      await click('market-filter-forex');
      expect(find.text('Scoped Lab'), findsOneWidget);
      expect(key('market-EURUSD'), findsOneWidget);
      expect(key('market-ETHUSDT'), findsNothing);

      await tester.enterText(input, 'BINANCE:ETHUSDT');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(key('market-ETHUSDT'), findsNothing);
      await click('preview34-market-clear-filters');
      expect(key('market-ETHUSDT'), findsOneWidget);
      expect(
          find.descendant(
              of: key('preview34-price-ETHUSDT'), matching: find.text('—')),
          findsOneWidget);
      await capture(tester, '$locale-320-scoped-search-broadened');
      final action =
          tester.widget<PreviewAction>(key('preview34-market-expand-scope'));
      expect(
          action.label,
          locale == 'ar'
              ? 'العودة للفلاتر الحالية'
              : 'Return to current filters');

      await tester.tap(input);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tester.widget<PreviewAction>(key('preview34-symbol')).label,
          'ETHUSDT');
      expect(chartLoads.last, (TradeSource.binance, 'ETHUSDT'));
      await click('preview34-tab-0');
      expect(
          tester.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      await click('preview34-market-expand-scope');
      expect(key('market-ETHUSDT'), findsNothing);
      await tester.enterText(input, '');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('Scoped Lab'), findsOneWidget);
      expect(key('market-EURUSD'), findsOneWidget);
      expect(key('market-ETHUSDT'), findsNothing);
      await capture(tester, '$locale-320-scoped-search-restored');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('rapid query changes restore the preceding browse scroll',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 208);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Preview34Markets(
          watch: watch,
          quotes: const {},
          refreshing: false,
          onRefresh: () {},
          onSelected: (_) {}),
    )));
    final rows = key('preview34-market-rows');
    await tester.drag(rows, const Offset(0, -88));
    await tester.pumpAndSettle();
    double offset() => tester.widget<ListView>(rows).controller!.offset;
    final before = offset();
    expect(before, greaterThan(0));
    await tester.enterText(find.byType(TextField), 'ETHUSDT');
    await tester.pumpAndSettle();
    expect(offset(), 0);
    await tester.enterText(find.byType(TextField), 'BTCUSDT');
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 0.01));
    expect(tester.takeException(), isNull);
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
                fontFamily:
                    code == 'ar' ? 'WatchWitnessArabic' : 'WatchWitnessLatin',
                fontFamilyFallback: const [
                  'WatchWitnessLatin',
                  'WatchWitnessArabic'
                ],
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
        final refresh = key('preview34-market-compact-refresh');
        final recovery = key('preview34-market-compact-search-scope');
        expect(refresh.hitTestable(), findsOneWidget);
        expect(recovery.hitTestable(), findsOneWidget);
        expect(tester.getRect(refresh).center.dy, lessThan(208));
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(refreshes, 1);

        // The optional quote action remains reachable by scrolling, but may
        // never push refresh/recovery below a keyboard-sized viewport.
        await tester.tap(key('preview34-market-compact-controls'));
        await tester.pumpAndSettle();
        final inspect = key('preview34-watchlist-inspect-menu');
        await tester.ensureVisible(inspect);
        await tester.pumpAndSettle();
        expect(inspect.hitTestable(), findsOneWidget);
        await tester.tap(inspect);
        await tester.pumpAndSettle();
        expect(key('preview34-watchlist-inspect-picker-BTCUSDT'), findsOneWidget);
        expect(key('preview34-watchlist-inspect-picker-ETHUSDT'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'BTCUSDT');
        expect(picks, ['BTCUSDT']);
        expect(refreshes, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
