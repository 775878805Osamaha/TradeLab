import 'dart:async';
import 'dart:convert';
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
import 'package:tradelab_flutter/engineering_preview/preview34_markets_browse.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

Finder _key(String key) => find.byKey(Key(key));
const _capturer = Key('market-browse-capture');

void main() {
  final capture = Platform.environment['TRADELAB_MARKETS_BROWSE_EVIDENCE'];
  if (capture != null) {
    setUpAll(() async {
      for (final (font, path) in [
        ('MarketsLatin', 'NotoSans-Regular.ttf'),
        ('MarketsArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(
                File('/usr/share/fonts/truetype/noto/$path').readAsBytesSync(),
              ))))
            .load();
      }
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale narrow Markets search and explicit refresh use existing chart owner',
        (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.physicalSize = const Size(240, 690);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final requests = <String>[];
      final markets = <String, Completer<PreviewMarketStat>>{
        for (final code in ['BTCUSDT', 'ETHUSDT'])
          code: Completer<PreviewMarketStat>(),
      };
      final opened = <(TradeSource, String)>[];
      await t.pumpWidget(RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(locale),
          theme: preview34Theme(
              locale == 'ar' ? Brightness.dark : Brightness.light,
              fontFamily: capture == null
                  ? null
                  : locale == 'ar'
                      ? 'MarketsArabic'
                      : 'MarketsLatin',
              fontFamilyFallback: capture == null
                  ? null
                  : const ['MarketsLatin', 'MarketsArabic']),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.25)),
              child: child!),
          home: Preview34Shell(
            dark: locale == 'ar',
            onDark: (_) {},
            locale: Locale(locale),
            onLocale: (_) {},
            statsLoader: (code) {
              requests.add(code);
              return markets[code]!.future;
            },
            marketLoader: (s, frame) async {
              opened.add((s.source, s.code));
              return PreviewFixture(
                  '',
                  'BINANCE:${s.code}',
                  '5',
                  [
                    for (var i = 0; i < 20; i++)
                      PineChartCandle(
                          const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                          1764547200000 + i * 300000,
                          1764547200000 + (i + 1) * 300000),
                  ],
                  const [],
                  null);
            },
          ),
        ),
      ));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final control = _key(label);
        expect(control.hitTestable(), findsOneWidget, reason: label);
        await t.tap(control);
        await t.pumpAndSettle();
      }

      await tap('preview34-tab-3');
      expect(opened.first, (TradeSource.binance, 'BTCUSDT'));
      expect(requests, isEmpty,
          reason: 'Markets is user-refreshed, not background polling');
      expect(_key('preview34-markets-unavailable-BTCUSDT'), findsOneWidget);
      expect(_key('preview34-markets-price-BTCUSDT'), findsNothing);
      if (capture != null) {
        t.view.physicalSize = const Size(320, 700);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final boundary =
              t.renderObject<RenderRepaintBoundary>(find.byKey(_capturer));
          final im = await boundary.toImage();
          try {
            final png = (await im.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-Markets-$locale-unavailable-Linux.png')
                .writeAsBytesSync(png.buffer
                    .asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            im.dispose();
          }
        });
        t.view.physicalSize = const Size(240, 690);
        await t.pumpAndSettle();
      }
      final input = find.descendant(
          of: _key('preview34-markets-browse'),
          matching: find.byType(TextField));
      await t.enterText(input, 'CTRADER:ETHUSDT');
      await t.pumpAndSettle();
      expect(_key('preview34-markets-empty'), findsOneWidget);
      final before = opened.length;
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(opened.length, before);

      await t.enterText(input, 'BINANCE:ETHUSDT');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      expect(_key('preview34-markets-row-BTCUSDT'), findsNothing);
      expect(_key('preview34-markets-row-ETHUSDT'), findsOneWidget);
      await tap('preview34-markets-refresh');
      expect(requests.toSet(), {'BTCUSDT', 'ETHUSDT'});
      expect(_key('preview34-markets-loading'), findsOneWidget);
      await tap('preview34-markets-chart-ETHUSDT');
      expect(
          t.widget<PreviewAction>(_key('preview34-symbol')).label, 'ETHUSDT');
      expect(opened.last, (TradeSource.binance, 'ETHUSDT'));

      final now = DateTime.now().millisecondsSinceEpoch;
      markets['BTCUSDT']!
          .complete(PreviewMarketStat('BTCUSDT', 81234.567, 1.3, now));
      markets['ETHUSDT']!
          .complete(PreviewMarketStat('BTCUSDT', 91000, 500, now));
      await t.pumpAndSettle();
      expect(
          t.widget<PreviewAction>(_key('preview34-symbol')).label, 'ETHUSDT');
      await tap('preview34-tab-3');
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      expect(_key('preview34-markets-unavailable-ETHUSDT'), findsOneWidget);
      await t.enterText(input, 'BINANCE:BTCUSDT');
      await t.pumpAndSettle();
      expect(t.widget<Text>(_key('preview34-markets-price-BTCUSDT')).data,
          '81234.567');
      expect(t.widget<Text>(_key('preview34-markets-change-BTCUSDT')).data,
          '+1.30%');
      expect(t.widget<Text>(_key('preview34-markets-time-BTCUSDT')).data,
          endsWith(' UTC'));
      await t.pump(const Duration(seconds: 11));
      await t.pumpAndSettle();
      expect(_key('preview34-markets-price-BTCUSDT'), findsNothing);
      expect(_key('preview34-markets-unavailable-BTCUSDT'), findsOneWidget);
      await t.tap(input);
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(opened.last, (TradeSource.binance, 'BTCUSDT'));
      expect(
          t.widget<PreviewAction>(_key('preview34-symbol')).label, 'BTCUSDT');
      expect(t.takeException(), isNull);
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale saves exact public pair into an inactive watchlist and restores it',
        (t) async {
      const prefs = 'tradelab-preview34-watchlist-v1';
      final ar = locale == 'ar';
      const focusName = 'Focus';
      final otherName = ar ? 'مساء' : 'Evening';
      FlutterSecureStorage.setMockInitialValues({
        prefs: jsonEncode({
          'version': 1,
          'activeCollection': 1,
          'nextCollectionId': 3,
          'favorites': ['XAUUSD', 'EURUSD'],
          'collections': [
            {'id': 1, 'name': focusName, 'symbols': ['BTCUSDT']},
            {'id': 2, 'name': otherName, 'symbols': []},
          ],
        }),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.physicalSize = const Size(240, 690);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final requests = <String>[];
      final opened = <(TradeSource, String)>[];

      Widget shell() => RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(locale),
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
            fontFamily: capture == null ? null : ar ? 'MarketsArabic' : 'MarketsLatin',
            fontFamilyFallback: capture == null ? null : const ['MarketsLatin', 'MarketsArabic'],
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Preview34Shell(
            dark: ar,
            onDark: (_) {},
            locale: Locale(locale),
            onLocale: (_) {},
            statsLoader: (code) async {
              requests.add(code);
              throw StateError('No price source in local watchlist test');
            },
            marketLoader: (s, frame) async {
              opened.add((s.source, s.code));
              return PreviewFixture(
                '', 'BINANCE:${s.code}', '5',
                [
                  for (var i = 0; i < 20; i++)
                    PineChartCandle(
                      const TradeCandle(5, 6, 4, 5, sourceVolume: 1),
                      1764547200000 + i * 300000,
                      1764547200000 + (i + 1) * 300000,
                    ),
                ],
                const [], null,
              );
            },
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        expect(finder, findsOneWidget);
        await t.ensureVisible(finder);
        await t.pumpAndSettle();
        expect(finder.hitTestable(), findsOneWidget);
        await t.tap(finder);
        await t.pumpAndSettle();
      }
      final input = find.descendant(
        of: _key('preview34-markets-browse'), matching: find.byType(TextField),
      );
      Future<void> filter() async {
        await t.enterText(input, 'BINANCE:ETHUSDT');
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
        expect(_key('preview34-markets-row-BTCUSDT'), findsNothing);
      }
      Future<Map> persisted() async =>
        jsonDecode((await const FlutterSecureStorage().read(key: prefs))!) as Map;

      await t.pumpWidget(shell());
      await t.pumpAndSettle();
      await tap(_key('preview34-tab-3'));
      await filter();
      final before = List.of(opened);
      await tap(_key('preview34-markets-watchlists-ETHUSDT'));
      expect(find.text('Binance Spot · ETHUSDT'), findsOneWidget);
      final add = _key('preview34-markets-watchlist-edit-2');
      expect(t.widget<PreviewAction>(add).visibleLabel, ar ? 'إضافة' : 'Add');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(((await persisted())['collections'][1] as Map)['symbols'], isEmpty);

      await tap(_key('preview34-markets-watchlists-ETHUSDT'));
      await tap(add);
      expect(opened, before);
      expect(requests, isEmpty);
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      expect(_key('preview34-markets-price-ETHUSDT'), findsNothing);
      final saved = await persisted();
      expect(saved['activeCollection'], 1);
      expect((saved['collections'][0] as Map)['symbols'], ['BTCUSDT']);
      expect((saved['collections'][1] as Map)['symbols'], ['ETHUSDT']);
      expect(saved['favorites'], ['XAUUSD', 'EURUSD']);

      // Recreate the actual Shell rather than the dialog or card alone.
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(shell());
      await t.pumpAndSettle();
      await tap(_key('preview34-tab-3'));
      await filter();
      await tap(_key('preview34-markets-watchlists-ETHUSDT'));
      expect(t.widget<PreviewAction>(add).visibleLabel, ar ? 'إزالة' : 'Remove');
      if (capture != null) {
        await t.runAsync(() async {
          final boundary = t.renderObject<RenderRepaintBoundary>(_key('market-browse-capture'));
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-Markets-Watchlists-$locale-Linux.png')
                .writeAsBytesSync(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(_key('preview34-tab-0'));
      expect(find.text(focusName), findsWidgets);
      expect(_key('preview34-market-row-BTCUSDT'), findsOneWidget);
      expect(_key('preview34-market-row-ETHUSDT'), findsNothing);
      await tap(_key('preview34-watchlist-switcher'));
      await tap(find.byKey(const ValueKey(('preview34-watchlist-collection', 2))));
      expect(_key('preview34-market-row-ETHUSDT'), findsOneWidget);
      expect(_key('preview34-market-row-BTCUSDT'), findsNothing);
      await tap(_key('preview34-tab-3'));
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      await tap(_key('preview34-markets-watchlists-ETHUSDT'));
      await tap(add);
      final removed = await persisted();
      expect(removed['activeCollection'], 2);
      expect((removed['collections'][1] as Map)['symbols'], isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  final receipt = Platform.environment['TRADELAB_MARKETS_PUBLIC_RECEIPT'];
  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale public Binance ticker receipt renders without time rebasing',
        (t) async {
      t.view.physicalSize = const Size(320, 750);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final body = jsonDecode(File(receipt!).readAsStringSync()) as Map;
      expect(body['source'], 'Binance Spot');
      final observed = body['atUtcMs'] as int;
      final quotes = <String, PreviewMarketStat>{
        for (final code in ['BTCUSDT', 'ETHUSDT'])
          code: PreviewMarketStat.decode(
              code, body['quotes'][code]['response'], observed),
      };
      await t.pumpWidget(RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
                locale == 'ar' ? Brightness.dark : Brightness.light,
                fontFamily: capture == null
                    ? null
                    : locale == 'ar'
                        ? 'MarketsArabic'
                        : 'MarketsLatin',
                fontFamilyFallback: capture == null
                    ? null
                    : const ['MarketsLatin', 'MarketsArabic']),
            home: Scaffold(
                body: Preview34MarketsBrowse(
              quotes: quotes,
              refreshing: false,
              onRefresh: () => fail('Not live HTTP'),
              onChart: (_) => fail('Not opened by inspection'),
              clock: () =>
                  DateTime.fromMillisecondsSinceEpoch(observed, isUtc: true),
            ))),
      ));
      await t.pumpAndSettle();
      for (final code in ['BTCUSDT', 'ETHUSDT']) {
        final quote = quotes[code]!;
        expect(t.widget<Text>(_key('preview34-markets-price-$code')).data,
            quote.last.toString());
        final iso =
            DateTime.fromMillisecondsSinceEpoch(quote.closeTime, isUtc: true)
                .toIso8601String();
        expect(t.widget<Text>(_key('preview34-markets-time-$code')).data,
            '${iso.substring(0, 10)} ${iso.substring(11, 19)} UTC');
      }
      if (capture != null) {
        await t.runAsync(() async {
          final im = await t
              .renderObject<RenderRepaintBoundary>(find.byKey(_capturer))
              .toImage();
          try {
            final bytes =
                (await im.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-Markets-$locale-public-receipt-Linux.png')
                .writeAsBytesSync(bytes.buffer
                    .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            im.dispose();
          }
        });
      }
    }, skip: receipt == null);
  }

  testWidgets(
      'the dedicated route independently rejects stale and crossed quotes',
      (t) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Preview34MarketsBrowse(
      quotes: {
        'BTCUSDT': PreviewMarketStat('BTCUSDT', 5, .1, now - 91000),
        'ETHUSDT': PreviewMarketStat('BTCUSDT', 6, .2, now),
      },
      refreshing: false,
      onRefresh: () => fail('Not automatically refreshed'),
      onChart: (_) => fail('Not automatically routed'),
    ))));
    expect(_key('preview34-markets-unavailable-BTCUSDT'), findsOneWidget);
    expect(_key('preview34-markets-unavailable-ETHUSDT'), findsOneWidget);
    expect(_key('preview34-markets-price-BTCUSDT'), findsNothing);
    expect(_key('preview34-markets-price-ETHUSDT'), findsNothing);
  });
}
