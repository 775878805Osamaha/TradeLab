import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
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
    testWidgets('$locale Markets reflows at 150% without changing the chart route', (t) async {
      final ar = locale == 'ar';
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(790, 475);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final now = DateTime.utc(2025, 12, 1, 12);
      final ms = now.millisecondsSinceEpoch;
      final opened = <String>[];
      var refreshes = 0;
      await t.pumpWidget(RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: Locale(locale),
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: capture == null ? null : ar ? 'MarketsArabic' : 'MarketsLatin',
              fontFamilyFallback: capture == null ? null :
                  const ['MarketsLatin', 'MarketsArabic']),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(body: Preview34MarketsBrowse(
            quotes: {
              'BTCUSDT': PreviewMarketStat('BTCUSDT', 100.5, 2, ms),
              'ETHUSDT': PreviewMarketStat('ETHUSDT', 25.75, -1, ms),
            },
            refreshing: false,
            onRefresh: () => refreshes++,
            onChart: (symbol) => opened.add(symbol.code),
            clock: () => now,
          )),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.descendant(of: _key('preview34-markets-sort'),
          matching: find.byType(Icon)), findsNothing);
      final btc = _key('preview34-markets-row-BTCUSDT');
      final eth = _key('preview34-markets-row-ETHUSDT');
      expect(t.getTopLeft(btc).dy, t.getTopLeft(eth).dy);
      expect(ar ? t.getTopLeft(btc).dx > t.getTopLeft(eth).dx
          : t.getTopLeft(btc).dx < t.getTopLeft(eth).dx, isTrue);
      expect(t.widget<Text>(_key('preview34-markets-price-ETHUSDT')).data, '25.75');
      if (capture != null) {
        await t.runAsync(() async {
          final boundary = t.renderObject<RenderRepaintBoundary>(_key('market-browse-capture'));
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-Markets-Wide-$locale-Linux.png')
                .writeAsBytesSync(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      t.view.physicalSize = const Size(650, 760);
      await t.pumpAndSettle();
      expect(t.getTopLeft(btc).dx, t.getTopLeft(eth).dx);
      expect(t.getTopLeft(btc).dy, lessThan(t.getTopLeft(eth).dy));
      final open = _key('preview34-markets-chart-ETHUSDT');
      await t.ensureVisible(open);
      expect(open.hitTestable(), findsOneWidget);
      await t.tap(open);
      expect(opened, ['ETHUSDT']);
      expect(refreshes, 0);
      expect(t.takeException(), isNull);
    });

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

  test('FULL Spot window rejects incoherent OHLC, volume or interval on exact decimals', () {
    final end = DateTime.utc(2025, 12, 1, 12).millisecondsSinceEpoch;
    final raw = <String, Object?>{
      'symbol': 'ETHUSDT', 'closeTime': end, 'openTime': end - 86400000,
      'lastPrice': '2.000000000000000001', 'priceChangePercent': '2.34',
      'openPrice': '1.9000', 'highPrice': '2.000000000000000001',
      'lowPrice': '1.8000', 'volume': '100.00000001',
      'quoteVolume': '199.123456780000000000', 'count': 4,
    };
    final valid = PreviewMarketStat.decode('ETHUSDT', raw, end);
    expect(valid.rollingWindow?.last, '2.000000000000000001');
    expect(valid.rollingWindow?.quoteVolume, '199.123456780000000000');
    expect(valid.rollingWindow?.tradeCount, 4);
    for (final invalid in [
      {...raw, 'highPrice': '2.000000000000000000'},
      {...raw, 'openPrice': '1.799999999999999999'},
      {...raw, 'openTime': end - 86399999},
      {...raw, 'quoteVolume': '-1.0'},
      {...raw, 'volume': null},
      {...raw, 'count': -1},
      {...raw, 'count': 0},
    ]) {
      final rejectedWindow = PreviewMarketStat.decode('ETHUSDT', invalid, end);
      expect(rejectedWindow.rollingWindow, isNull);
      expect(rejectedWindow.symbol, 'ETHUSDT',
        reason: 'Retain the independently admitted lightweight ticker');
    }
    expect(() => PreviewMarketStat.decode('BTCUSDT', raw, end), throwsFormatException);
    expect(() => PreviewMarketStat.decode('ETHUSDT', raw, end + 90001), throwsFormatException);
  });

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale quote details pins exact rolling values, no stale reopen or routing',
        (t) async {
      final ar = locale == 'ar';
      t.view.physicalSize = const Size(240, 710);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final held = Platform.environment['TRADELAB_MARKETS_PUBLIC_RECEIPT'];
      final body = held == null ? null : jsonDecode(File(held).readAsStringSync()) as Map;
      if (body != null) expect(body['source'], 'Binance Spot');
      var now = body?['atUtcMs'] as int? ?? DateTime.utc(2025, 12, 1, 12).millisecondsSinceEpoch;
      final raw = body == null ? <String, dynamic>{
        'symbol': 'ETHUSDT', 'closeTime': now, 'openTime': now - 86400000,
        'lastPrice': '123.45678900', 'priceChangePercent': '-2.75',
        'openPrice': '126.94682600', 'highPrice': '130.05000000',
        'lowPrice': '121.45000000', 'volume': '10000.12345678',
        'quoteVolume': '1250015.43209750', 'weightedAvgPrice': '125.00000000',
        'firstId': 7000, 'lastId': 7531, 'count': 532,
      } : (body['quotes']['ETHUSDT']['response'] as Map).cast<String, dynamic>();
      final admitted = PreviewMarketStat.decode('ETHUSDT', raw, now);
      final quotes = ValueNotifier<Map<String, PreviewMarketStat>>({'ETHUSDT': admitted});
      addTearDown(quotes.dispose);
      var refreshes = 0;
      final chartOpens = <(TradeSource, String)>[];
      await t.pumpWidget(RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(locale),
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
            fontFamily: capture == null ? null : ar ? 'MarketsArabic' : 'MarketsLatin',
            fontFamilyFallback: capture == null ? null : const ['MarketsLatin', 'MarketsArabic']),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(body: ValueListenableBuilder<Map<String, PreviewMarketStat>>(
            valueListenable: quotes,
            builder: (context, data, _) => Preview34MarketsBrowse(
              quotes: data, refreshing: false, onRefresh: () => refreshes++,
              onChart: (s) => chartOpens.add((s.source, s.code)), clock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
            ),
          )),
        ),
      ));
      await t.pumpAndSettle();
      final input = find.descendant(of: _key('preview34-markets-browse'),
        matching: find.byType(TextField));
      await t.enterText(input, 'BINANCE:ETHUSDT');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();

      Future<void> details() async {
        final action = _key('preview34-markets-details-ETHUSDT');
        expect(action.hitTestable(), findsOneWidget);
        await t.tap(action);
        await t.pumpAndSettle();
      }
      String metric(String name) => t.widget<SelectableText>(_key('preview34-quote-$name')).data!;
      String utc(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
        .toIso8601String().replaceFirst('T', ' ').replaceFirst('Z', ' UTC');

      await details();
      expect(find.text('Binance Spot · ETHUSDT'), findsOneWidget);
      expect(metric('end'), utc(raw['closeTime'] as int));
      expect(metric('last'), raw['lastPrice']);
      Future<void> captureDetails(String section) async {
        if (capture == null) return;
        await t.runAsync(() async {
          final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_capturer));
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-QuoteDetails-$locale-$section-Linux.png')
                .writeAsBytesSync(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await captureDetails('overview');
      expect(metric('start'), utc(raw['openTime'] as int));
      expect(metric('open'), raw['openPrice']);
      expect(metric('high'), raw['highPrice']);
      expect(metric('low'), raw['lowPrice']);
      expect(metric('base-volume'), raw['volume']);
      expect(metric('quote-volume'), raw['quoteVolume']);
      expect(metric('trades'), '${raw['count']}');
      await t.ensureVisible(_key('preview34-quote-trades'));
      await t.pumpAndSettle();
      final footerCenter = t.getCenter(_key('preview34-quote-trades'));
      expect(footerCenter.dy, inInclusiveRange(0, 710));
      await captureDetails('volume');
      expect(metric('weighted-average'), raw['weightedAvgPrice']);
      expect(metric('trade-id-range'), "#${raw['firstId']} / #${raw['lastId']}");
      await t.ensureVisible(_key('preview34-quote-trade-id-note'));
      await t.pumpAndSettle();
      expect(_key('preview34-quote-trade-id-note').hitTestable(), findsOneWidget);
      await captureDetails('trade-window');
      now += 120000;
      // Even when the old value remains in the dependency, the already-open
      // snapshot stays frozen while a new route must reject the stale entry.
      quotes.value = {'ETHUSDT': admitted};
      await t.pumpAndSettle();
      expect(metric('last'), raw['lastPrice'],
        reason: 'An open historical snapshot does not rebind to another price.');
      expect(metric('end'), utc(raw['closeTime'] as int));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      await details();
      expect(_key('preview34-quote-unavailable'), findsOneWidget);
      expect(_key('preview34-quote-last'), findsNothing);
      expect(refreshes, 0);
      expect(chartOpens, isEmpty);
      final open = _key('preview34-quote-open-chart');
      expect(open.hitTestable(), findsOneWidget);
      expect(t.getSize(open).height, greaterThanOrEqualTo(44));
      await t.tap(open);
      await t.pumpAndSettle();
      expect(_key('preview34-quote-detail'), findsNothing);
      expect(chartOpens, [(TradeSource.binance, 'ETHUSDT')]);
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      expect(refreshes, 0);
      expect(t.takeException(), isNull);
    });
  }

  for (final locale in ['ar', 'en']) {
    testWidgets('$locale Watchlist hold inspects exact price without changing scope or opening chart',
        (t) async {
      final ar = locale == 'ar';
      FlutterSecureStorage.setMockInitialValues({});
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final group = watch.createCollection(ar ? 'مراقبة فورية' : 'Spot watch')!;
      watch.toggleFavorite('ETHUSDT');
      final held = Platform.environment['TRADELAB_MARKETS_PUBLIC_RECEIPT'];
      final body = held == null ? null : jsonDecode(File(held).readAsStringSync()) as Map;
      var now = body?['atUtcMs'] as int? ?? DateTime.utc(2025, 12, 1, 12).millisecondsSinceEpoch;
      final raw = body == null ? <String, dynamic>{
        'symbol': 'ETHUSDT', 'closeTime': now, 'openTime': now - 86400000,
        'lastPrice': '123.45678900', 'priceChangePercent': '-2.75',
        'openPrice': '126.94682600', 'highPrice': '130.05000000',
        'lowPrice': '121.45000000', 'volume': '10000.12345678',
        'quoteVolume': '1500027.69382910', 'count': 532,
      } : (body['quotes']['ETHUSDT']['response'] as Map).cast<String, dynamic>();
      final admitted = PreviewMarketStat.decode('ETHUSDT', raw, now);
      t.view.physicalSize = const Size(240, 710);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var refreshes = 0;
      final chart = <(TradeSource, String)>[];
      await t.pumpWidget(RepaintBoundary(
        key: _capturer,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          locale: Locale(locale),
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
            fontFamily: capture == null ? null : ar ? 'MarketsArabic' : 'MarketsLatin',
            fontFamilyFallback: capture == null ? null : const ['MarketsLatin', 'MarketsArabic']),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(body: Preview34Markets(
            watch: watch,
            quotes: {'ETHUSDT': admitted}, refreshing: false,
            onRefresh: () => refreshes++,
            onSelected: (symbol) => chart.add((symbol.source, symbol.code)),
            clock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
          )),
        ),
      ));
      await t.pumpAndSettle();
      final input = find.descendant(of: _key('preview34-market-search-slot'),
        matching: find.byType(TextField));
      await t.enterText(input, 'BINANCE:ETHUSDT');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();

      expect(t.takeException(), isNull,
        reason: '$locale scoped Watchlist query fits at 240dp with large text');
      final scope = _key('preview34-market-expand-scope');
      expect(scope.hitTestable(), findsOneWidget);
      expect(t.getSize(scope).height, greaterThanOrEqualTo(44));
      expect(t.getRect(scope).right, lessThanOrEqualTo(240));
      final row = _key('preview34-market-open-ETHUSDT');
      expect(row.hitTestable(), findsOneWidget);
      expect(_key('preview34-market-open-BTCUSDT'), findsNothing);
      final semantics = t.ensureSemantics();
      try {
        await t.pumpAndSettle();
        final node = t.getSemantics(row).getSemanticsData();
        expect(node.hasAction(ui.SemanticsAction.tap), isTrue);
        expect(node.hasAction(ui.SemanticsAction.longPress), isTrue);
        expect(node.customSemanticsActionIds?.map(
          (id) => CustomSemanticsAction.getAction(id)?.label),
          contains(ar ? 'تفاصيل سوق ETHUSDT' : 'ETHUSDT quote details'));
      } finally {
        semantics.dispose();
      }
      await t.longPress(row);
      await t.pumpAndSettle();
      expect(find.text('Binance Spot · ETHUSDT'), findsOneWidget);
      expect(t.widget<SelectableText>(_key('preview34-quote-last')).data, raw['lastPrice']);
      expect(chart, isEmpty);
      expect(refreshes, 0);
      expect(watch.activeCollectionId, group);
      expect(watch.favorites, {'ETHUSDT'});
      expect(t.takeException(), isNull, reason: '$locale touch detail layout fits');
      if (capture != null) {
        await t.runAsync(() async {
          final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_capturer));
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$capture/TradeLab-WatchlistQuote-$locale-Linux.png')
                .writeAsBytesSync(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');

      // Focus the real row descendant and use its distinct secondary shortcut.
      Focus.of(t.element(_key('market-ETHUSDT'))).requestFocus();
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(_key('preview34-quote-detail'), findsOneWidget);
      expect(chart, isEmpty);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();

      Future<void> tap(String key) async {
        final target = _key(key);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget, reason: key);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      now += 120000;
      await tap('preview34-market-sort');
      await tap('preview34-watchlist-inspect-menu');
      expect(_key('preview34-watchlist-inspect-picker-BTCUSDT'), findsNothing);
      await tap('preview34-watchlist-inspect-picker-ETHUSDT');
      expect(_key('preview34-quote-unavailable'), findsOneWidget);
      expect(_key('preview34-quote-last'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      await tap('preview34-market-open-ETHUSDT');
      expect(chart, [(TradeSource.binance, 'ETHUSDT')]);
      chart.clear();

      // Mutation outside the drawer must not activate an out-of-scope row.
      await t.longPress(row);
      await t.pumpAndSettle();
      watch.toggleFavorite('ETHUSDT');
      await t.pumpAndSettle();
      await tap('preview34-quote-open-chart');
      expect(chart, isEmpty);
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      watch.toggleFavorite('ETHUSDT');
      await t.pumpAndSettle();

      await t.longPress(row);
      await t.pumpAndSettle();
      await tap('preview34-quote-open-chart');
      expect(_key('preview34-quote-detail'), findsNothing);
      expect(chart, [(TradeSource.binance, 'ETHUSDT')]);
      expect(watch.activeCollectionId, group);
      expect(watch.favorites, {'ETHUSDT'});
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
      expect(refreshes, 0);

      // Moving from the same real frozen quote changes both lists without
      // switching the collection, requesting a quote, or opening a chart.
      await t.longPress(row);
      await t.pumpAndSettle();
      await tap('preview34-quote-move-symbol');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(watch.favorites, {'ETHUSDT'});
      expect(_key('preview34-quote-move-symbol'), findsOneWidget);
      await tap('preview34-quote-move-symbol');
      expect(find.text(ar ? 'من: مراقبة فورية · Binance Spot'
          : 'From: Spot watch · Binance Spot'), findsOneWidget);
      final destination = find.byKey(const ValueKey<(String, int?)>(
        ('preview34-watchlist-move-destination', null),
      ));
      expect(destination, findsOneWidget, reason: 'Favorites is a real destination');
      await t.ensureVisible(destination);
      await t.pumpAndSettle();
      expect(destination.hitTestable(), findsOneWidget);
      await t.tap(destination);
      await t.pumpAndSettle();
      expect(_key('preview34-quote-symbol-moved'), findsOneWidget);
      expect(_key('preview34-quote-move-symbol'), findsNothing);
      expect(_key('preview34-quote-open-chart'), findsNothing);
      expect(watch.activeCollectionId, group);
      expect(watch.favorites, isEmpty);
      final eth = tradeSymbols.singleWhere((s) => s.code == 'ETHUSDT');
      expect(watch.publicTargets(eth).singleWhere((t) => t.id == null).saved, isTrue);
      expect(chart, [(TradeSource.binance, 'ETHUSDT')]);
      expect(refreshes, 0);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(row, findsNothing);
      expect(t.widget<TextField>(input).controller!.text, 'BINANCE:ETHUSDT');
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
