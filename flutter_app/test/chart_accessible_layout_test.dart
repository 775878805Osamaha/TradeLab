import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/theme/tradelab_theme.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

class _EmptyJournal implements PaperJournalStore {
  @override
  Future<List<LedgerEntry>> list(String key) async => const [];
  @override
  Future<void> add(LedgerEntry entry) async =>
      throw UnsupportedError('test fixture');
  @override
  Future<void> delete(String accountKey, int id) async =>
      throw UnsupportedError('test fixture');
  @override
  Future<void> closeTrade(String accountKey, int id,
          {required double exitPrice, required int timestampMs}) async =>
      throw UnsupportedError('test fixture');
  @override
  Future<void> close() async {}
}

http.Response _response(http.Request request) {
  if (request.url.path != '/api/v3/klines') {
    return http.Response('{"error":"offline test fixture"}', 503);
  }
  final interval = request.url.queryParameters['interval'];
  final period = switch (interval) {
    '1m' => 60000,
    '15m' => 900000,
    _ => throw StateError('Unsupported fixture interval: $interval'),
  };
  final start = (1700000000000 ~/ period) * period;
  return http.Response(
      jsonEncode(List.generate(100, (i) {
        final ms = start + i * period;
        final open = 35000 + i;
        final close = open + (i.isEven ? 12 : -9);
        return [
          ms,
          '$open',
          '${open + 15}',
          '${open - 15}',
          '$close',
          '${i % 11 + 1}',
          ms + period - 1
        ];
      })),
      200);
}

Future<void> _font(String name, String env) async {
  final path = Platform.environment[env];
  if (path == null) throw StateError('Missing capture font: $env');
  final bytes = File(path).readAsBytesSync();
  await (FontLoader(name)..addFont(Future.value(ByteData.sublistView(bytes))))
      .load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final render = Platform.environment['TRADELAB_CHART_A11Y_RENDER'];
  if (render != null) {
    setUpAll(() async {
      await _font('Roboto', 'EVIDENCE_ROBOTO');
      await _font('Noto Sans Arabic', 'EVIDENCE_ARABIC');
      await _font('MaterialIcons', 'EVIDENCE_ICONS');
    });
  }
  for (final locale in ['ar', 'en']) {
    testWidgets(
        'large text chart preserves ticker, labels, touch and source in $locale',
        (tester) async {
      final ar = locale == 'ar';
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await tester.binding.setSurfaceSize(const Size(260, 590));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      try {
        final market = MarketController(
            api: MarketApi(
                client: MockClient(
              (request) async => _response(request),
            )),
            clock: () => DateTime.utc(2026, 12, 7, 12));
        addTearDown(market.dispose);
        final journal = PaperJournalController(store: _EmptyJournal());
        addTearDown(journal.dispose);
        var theme = ar ? TradeTheme.dark() : TradeTheme.light();
        if (render != null) {
          theme = theme.copyWith(
              textTheme: theme.textTheme.apply(
            fontFamily: 'Roboto',
            fontFamilyFallback: ['Noto Sans Arabic'],
          ));
        }
        const root = Key('accessible-chart-root');
        await tester.pumpWidget(RepaintBoundary(
            key: root,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(locale),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.85),
                  padding: const EdgeInsets.only(bottom: 22),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: TradeLabShell(
                  controller: market,
                  journal: journal,
                  darkMode: ar,
                  onDarkModeChanged: (_) {}),
            )));
        await tester.pumpAndSettle();

        final symbol = keyed('symbol-picker');
        final timeframe = keyed('timeframe-picker');
        final indicator = keyed('chart-header-indicator-action');
        final toolbar = keyed('chart-reference-toolbar');
        final rail = keyed('chart-toggle-drawing-rail');
        final tab = keyed('trade-shell-tab-1');

        Future<void> capture(String kind) async {
          if (render == null) return;
          final boundary =
              tester.renderObject<RenderRepaintBoundary>(find.byKey(root));
          final bytes = await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            try {
              return await image.toByteData(format: ui.ImageByteFormat.png);
            } finally {
              image.dispose();
            }
          });
          Directory(render).createSync(recursive: true);
          File('$render/260-a11y-${ar ? "dark" : "light"}-$locale-$kind.png')
              .writeAsBytesSync(bytes!.buffer
                  .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        }

        void checkChartControls() {
          expect(tester.takeException(), isNull);
          for (final element in [symbol, timeframe, indicator, rail]) {
            expect(element.hitTestable(), findsOneWidget);
          }
          for (final element in [symbol, timeframe]) {
            final size = tester.getSize(element);
            expect(size.width, greaterThanOrEqualTo(44));
            expect(size.height, greaterThanOrEqualTo(48));
          }
          expect(tester.getRect(toolbar).bottom,
              lessThanOrEqualTo(tester.getTopLeft(tab).dy));
          expect(tester.getRect(tab).bottom, closeTo(568, .01));
        }

        RenderParagraph textLayout(Finder text) {
          expect(text, findsOneWidget);
          return tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
        }

        checkChartControls();
        final time = ar ? 'اختيار الفريم:' : 'Choose timeframe:';
        expect(tester.getSemantics(timeframe).label, contains(time));
        final gold =
            ar ? 'اختيار الرمز: GOLD · XAUUSD' : 'Choose symbol: GOLD · XAUUSD';
        expect(tester.getSemantics(symbol).label, contains(gold));
        // Real-device-shaped evidence uses actual Roboto/Arabic fonts.
        // Ahem's deliberately oversized glyphs can elide a ticker, but the
        // full spoken label, tap targets, plot and scroll remain mandatory.
        void checkTicker(Finder text) {
          final paragraph = textLayout(text);
          expect(paragraph.size.height, greaterThan(0));
          if (render != null) expect(paragraph.didExceedMaxLines, isFalse);
        }

        for (final text in ['GOLD', 'XAUUSD']) {
          final found = find.descendant(of: symbol, matching: find.text(text));
          checkTicker(found);
        }
        await capture('gold');

        await tester.tap(symbol);
        await tester.pumpAndSettle();
        await tester.enterText(keyed('chart-symbol-search'), 'BTC');
        await tester.pumpAndSettle();
        await tester.tap(keyed('chart-symbol-option-BTCUSDT'));
        await tester.pumpAndSettle();
        checkChartControls();
        final btc = ar ? 'اختيار الرمز: BTCUSDT' : 'Choose symbol: BTCUSDT';
        expect(tester.getSemantics(symbol).label, contains(btc));
        final loaded =
            find.descendant(of: symbol, matching: find.text('BTCUSDT'));
        checkTicker(loaded);
        expect(keyed('chart-gesture-area'), findsOneWidget);
        expect(keyed('chart-source-empty'), findsNothing);
        await capture('btc');
        final drawings = find.descendant(
          of: toolbar,
          matching: find.byTooltip('أدوات الرسم'),
        );
        await tester.ensureVisible(drawings);
        await tester.pumpAndSettle();
        expect(drawings.hitTestable(), findsOneWidget);
        expect(tester.getSize(drawings).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }
}
