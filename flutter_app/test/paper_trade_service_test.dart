import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_paper_journal.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_glyph.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/paper/paper_order_sheet.dart';
import 'package:tradelab_flutter/paper/paper_trade_service.dart';

class _QuoteProvider implements PaperQuoteProvider {
  _QuoteProvider(this.quote);
  MarketQuote quote;
  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async => quote;
}

class _WaitingQuoteProvider implements PaperQuoteProvider {
  final reply = Completer<MarketQuote>();
  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) => reply.future;
}

class _Store implements PaperJournalStore {
  final rows = <LedgerEntry>[];
  @override
  Future<List<LedgerEntry>> list(String key) async =>
      rows.where((e) => e.accountKey == key).toList(growable: false);
  @override
  Future<void> add(LedgerEntry entry) async {
    rows.add(
      LedgerEntry(
        id: rows.length + 1,
        accountKey: entry.accountKey,
        kind: entry.kind,
        timestampMs: entry.timestampMs,
        openedAtMs: entry.openedAtMs,
        symbol: entry.symbol,
        side: entry.side,
        quantity: entry.quantity,
        entryPrice: entry.entryPrice,
        exitPrice: entry.exitPrice,
        amount: entry.amount,
        fee: entry.fee,
      ),
    );
  }

  @override
  Future<void> closeTrade(
    String key,
    int id, {
    required double exitPrice,
    required int timestampMs,
  }) async {
    final index = rows.indexWhere(
      (e) =>
          e.accountKey == key &&
          e.id == id &&
          e.kind == LedgerKind.openTrade &&
          e.timestampMs <= timestampMs,
    );
    if (index < 0) throw StateError('not open');
    final old = rows[index];
    rows[index] = LedgerEntry(
      id: old.id,
      accountKey: old.accountKey,
      kind: LedgerKind.closedTrade,
      symbol: old.symbol,
      side: old.side,
      quantity: old.quantity,
      entryPrice: old.entryPrice,
      exitPrice: exitPrice,
      timestampMs: timestampMs,
      openedAtMs: old.openedAtMs,
    );
  }

  @override
  Future<void> delete(String key, int id) async {
    rows.removeWhere((e) => e.accountKey == key && e.id == id);
  }

  @override
  Future<void> close() async {}
}

void main() {
  const symbol = TradeSymbol(
    'XAUUSD',
    'الذهب',
    InstrumentKind.gold,
    TradeSource.ctrader,
  );
  const time = 1790000000000;
  MarketQuote quote(
    double bid,
    double ask, {
    int timestamp = time,
    TradeSource source = TradeSource.ctrader,
  }) =>
      MarketQuote(
        symbol: 'XAUUSD',
        source: source,
        bid: bid,
        ask: ask,
        timestampMs: timestamp,
      );

  testWidgets(
      'local journal copies reconciled closes and fences account switches', (
    tester,
  ) async {
    final store = _Store();
    await store.add(const LedgerEntry(
      id: 0,
      accountKey: 'local:guest',
      kind: LedgerKind.closedTrade,
      timestampMs: time,
      symbol: 'XAUUSD',
      side: PaperSide.buy,
      quantity: 2,
      entryPrice: 15,
      exitPrice: 20,
      fee: 1,
    ));
    final journal = PaperJournalController(store: store);
    addTearDown(journal.dispose);
    await journal.useAccount(null);
    final service = PaperTradeService(
      quotes: _QuoteProvider(quote(2000, 2001)),
      journal: journal,
    );
    final writes = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Preview34PaperJournal(symbol: symbol, service: service),
    )));
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    final copy = find.byKey(const Key('preview34-paper-copy-summary'));
    await tester.tap(copy);
    await tester.pump();
    expect(jsonDecode(writes.single)['net_realized'], 9);
    expect(jsonDecode(writes.single)['sides']['long']['net_realized'], 9);
    expect(jsonDecode(writes.single)['sides']['short']['closed_count'], 0);
    expect(jsonDecode(writes.single)['recorded_closed_fees'], 1);
    final staleCallback = tester.widget<TextButton>(copy).onPressed!;
    await journal.useAccount('11');
    staleCallback();
    await tester.pumpAndSettle();
    expect(copy, findsNothing);
    expect(writes, hasLength(1));
  });

  test(
    'paper BUY uses ask and closes at bid, never broker execution',
    () async {
      var now = time;
      final journal = PaperJournalController(store: _Store());
      addTearDown(journal.dispose);
      await journal.useAccount('11');
      final feed = _QuoteProvider(quote(2000, 2000.4));
      final service = PaperTradeService(
        quotes: feed,
        journal: journal,
        nowMs: () => now,
      );
      final prepared = await service.prepare(symbol);
      await service.open(
        symbol: symbol,
        side: PaperSide.buy,
        units: 2,
        prepared: prepared,
      );
      final open = journal.entries.single;
      expect(open.kind, LedgerKind.openTrade);
      expect(open.entryPrice, 2000.4);
      expect(calculateLedgerReport(journal.entries).netProfit, 0);
      now += 10000;
      feed.quote = quote(2010, 2010.3, timestamp: now);
      final closing = await service.prepare(symbol);
      await service.close(position: open, prepared: closing);
      final closed = journal.entries.single;
      expect(closed.kind, LedgerKind.closedTrade);
      expect(closed.exitPrice, 2010);
      expect(closed.realizedPnl, closeTo(19.2, .00001));
    },
  );

  test('paper SELL opens at bid and closes at ask', () async {
    var now = time;
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _QuoteProvider(quote(2000, 2000.4));
    final service = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => now,
    );
    await service.open(
      symbol: symbol,
      side: PaperSide.sell,
      units: 1,
      prepared: await service.prepare(symbol),
    );
    final open = journal.entries.single;
    expect(open.entryPrice, 2000);
    now += 10000;
    feed.quote = quote(1990, 1990.3, timestamp: now);
    await service.close(
      position: open,
      prepared: await service.prepare(symbol),
    );
    expect(journal.entries.single.realizedPnl, closeTo(9.7, .00001));
  });

  test('stale quote and account switch never write a paper trade', () async {
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _QuoteProvider(quote(2000, 2000.2, timestamp: time - 91000));
    final service = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => time,
    );
    await expectLater(
      service.prepare(symbol),
      throwsA(isA<MarketDataException>()),
    );
    feed.quote = quote(2000, 2000.2);
    final prepared = await service.prepare(symbol);
    await journal.useAccount('12');
    await expectLater(
      service.open(
        symbol: symbol,
        side: PaperSide.buy,
        units: 1,
        prepared: prepared,
      ),
      throwsStateError,
    );
    expect(journal.entries, isEmpty);
  });

  test('a quote cannot survive a round trip to another account', () async {
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _WaitingQuoteProvider();
    final waiting = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => time,
    );
    final started = waiting.prepare(symbol);
    final failed = expectLater(started, throwsA(isA<MarketDataException>()));
    await journal.useAccount('12');
    await journal.useAccount('11');
    feed.reply.complete(quote(2000, 2000.4));
    await failed;
    final service = PaperTradeService(
      quotes: _QuoteProvider(quote(2000, 2000.4)),
      journal: journal,
      nowMs: () => time,
    );
    final prepared = await service.prepare(symbol);
    await journal.useAccount('12');
    await journal.useAccount('11');
    await expectLater(
      service.open(
        symbol: symbol,
        side: PaperSide.buy,
        units: 1,
        prepared: prepared,
      ),
      throwsStateError,
    );
    expect(journal.entries, isEmpty);
  });

  test(
    'a quote admits exactly one local write, only from its issuer',
    () async {
      final journal = PaperJournalController(store: _Store());
      addTearDown(journal.dispose);
      await journal.useAccount('11');
      final feed = _QuoteProvider(quote(2000, 2000.4));
      final first = PaperTradeService(
        quotes: feed,
        journal: journal,
        nowMs: () => time,
      );
      final other = PaperTradeService(
        quotes: feed,
        journal: journal,
        nowMs: () => time,
      );
      final prepared = await first.prepare(symbol);
      await expectLater(
        other.open(
          symbol: symbol,
          side: PaperSide.buy,
          units: 1,
          prepared: prepared,
        ),
        throwsStateError,
      );
      final accepted = first.open(
        symbol: symbol,
        side: PaperSide.buy,
        units: 1,
        prepared: prepared,
      );
      await expectLater(
        first.open(
          symbol: symbol,
          side: PaperSide.sell,
          units: 2,
          prepared: prepared,
        ),
        throwsStateError,
      );
      await accepted;
      expect(journal.entries.single.side, PaperSide.buy);
      expect(journal.entries.single.entryPrice, 2000.4);
      expect(journal.entries.single.quantity, 1);
    },
  );

  test('refuses a source that does not match the selected symbol', () async {
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _QuoteProvider(
      quote(2000, 2000.4, source: TradeSource.binance),
    );
    final service = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => time,
    );
    await expectLater(
      service.prepare(symbol),
      throwsA(isA<MarketDataException>()),
    );
    expect(journal.entries, isEmpty);
  });

  test('quote expires while user confirms an order', () async {
    var now = time;
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final service = PaperTradeService(
      quotes: _QuoteProvider(quote(2000, 2000.4)),
      journal: journal,
      nowMs: () => now,
    );
    final prepared = await service.prepare(symbol);
    now += 61000;
    await expectLater(
      service.open(
        symbol: symbol,
        side: PaperSide.buy,
        units: 1,
        prepared: prepared,
      ),
      throwsStateError,
    );
    expect(journal.entries, isEmpty);
  });

  testWidgets('refresh after expiry and confirm one visible simulator order', (
    tester,
  ) async {
    var now = time;
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _QuoteProvider(quote(2000, 2000.4));
    final service = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => now,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      PaperOrderSheet(symbol: symbol, service: service),
                );
              },
              child: const Text('open paper'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open paper'));
    await tester.pumpAndSettle();
    expect(find.text('ASK: 2000.4'), findsOneWidget);
    final submit = find.byKey(const Key('paper-open-local-position'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.textContaining('سعر 2000.4'), findsOneWidget);
    // The quote expires while the user is deciding in the modal.
    now += 61000;
    await tester.tap(find.text('فتح تجريبي'));
    await tester.pumpAndSettle();
    expect(journal.entries, isEmpty);
    expect(find.byKey(const Key('paper-local-order-feedback')), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    feed.quote = quote(2010, 2010.3, timestamp: now);
    final reload = find.byKey(const Key('paper-refresh-verified-quote'));
    await tester.ensureVisible(reload);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.text('ASK: 2010.3'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '١٫٢٥');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paper-local-order-feedback')), findsNothing);
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('تأكيد صفقة تجريبية'), findsOneWidget);
    expect(find.textContaining('1.25 وحدة عند سعر 2010.3'), findsOneWidget);
    await tester.tap(find.text('فتح تجريبي'));
    await tester.pumpAndSettle();
    final position = journal.entries.single;
    expect(position.quantity, 1.25);
    expect(position.entryPrice, 2010.3);
    expect(position.side, PaperSide.buy);
    expect(tester.takeException(), isNull);
  });

  final evidenceFont = Platform.environment['TRADELAB_PAPER_EVIDENCE_FONTS'];
  if (evidenceFont != null) {
    setUpAll(() async {
      for (final (family, filename) in [
        ('Roboto', 'NotoSans-Regular'),
        ('sans-serif', 'NotoSans-Regular'),
        ('PaperLatin', 'NotoSans-Regular'),
        ('PaperArabic', 'NotoSansArabic-Regular'),
      ]) {
        final file = File('$evidenceFont/$filename.ttf');
        await (FontLoader(family)
              ..addFont(Future.value(
                ByteData.sublistView(file.readAsBytesSync()),
              )))
            .load();
      }
    });
  }

  for (final lang in ['ar', 'en']) {
    testWidgets(
        '$lang Preview chart opens, journals, then closes one simulation',
        (tester) async {
      final store = _Store();
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final ar = lang == 'ar';
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const renderKey = Key('paper-journey-render');
      MarketQuote spot(double bid, double ask) => MarketQuote(
            source: TradeSource.binance,
            symbol: 'BTCUSDT',
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            bid: bid,
            ask: ask,
          );
      final quotes = _QuoteProvider(spot(100, 101));
      Future<PreviewFixture> candles(TradeSymbol symbol, String step) async =>
          PreviewFixture(
              'Synthetic test data',
              'BINANCE:${symbol.code}',
              step,
              [
                for (var i = 0; i < 18; i++)
                  PineChartCandle(
                    TradeCandle(98.0 + i % 4, 105.0, 96.0, 101.0,
                        sourceVolume: 21.0),
                    1700000000000 + i * 300000,
                    1700000000000 + (i + 1) * 300000,
                  ),
              ],
              const [],
              null);
      await tester.pumpWidget(RepaintBoundary(
        key: renderKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: evidenceFont == null
                  ? null
                  : (ar ? 'PaperArabic' : 'PaperLatin'),
              fontFamilyFallback:
                  evidenceFont == null ? null : ['PaperLatin', 'PaperArabic']),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onAccount: () {},
            onImmersive: (_) {},
            loadMarket: candles,
            loadOlderMarket: (sym, step, _) => candles(sym, step),
            paperQuoteProvider: quotes,
            paperJournalStore: store,
          )),
        ),
      ));
      await tester.pumpAndSettle();
      Finder key(String value) => find.byKey(ValueKey(value));
      Future<void> tap(String target) async {
        await tester.ensureVisible(key(target));
        expect(key(target).hitTestable(), findsOneWidget);
        await tester.tap(key(target));
        await tester.pumpAndSettle();
      }

      Future<void> capture(String name) async {
        final out = Platform.environment['TRADELAB_PAPER_EVIDENCE_RENDER'];
        if (out == null) return;
        final render =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(renderKey));
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            Directory(out).createSync(recursive: true);
            File('$out/$lang-$name.png').writeAsBytesSync(data.buffer
                .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await tap('preview34-chart-more');
      await tap('preview34-chart-paper-local');
      final panel = find.byType(PaperOrderSheet);
      expect(panel, findsOneWidget);
      Finder vectorIn(Finder parent, IconData icon) => find.descendant(
            of: parent,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is PreviewGlyph &&
                  w.glyph == icon &&
                  PreviewGlyph.supported.contains(icon),
            ),
          );
      for (final icon in [Icons.refresh, Icons.check, Icons.show_chart]) {
        expect(vectorIn(panel, icon), findsOneWidget);
        expect(
            find.descendant(
                of: vectorIn(panel, icon), matching: find.byType(CustomPaint)),
            findsOneWidget);
      }
      await capture('order-controls');
      await tester.enterText(find.byType(TextField), '2');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tap('paper-open-local-position');
      expect(
          find.textContaining(ar ? 'سعر 101.0' : 'at 101.0'), findsOneWidget);
      await capture('confirm-local');
      await tester.tap(find.text(ar ? 'فتح تجريبي' : 'Record simulation'));
      await tester.pumpAndSettle();
      expect(store.rows.single.entryPrice, 101);
      expect(store.rows.single.quantity, 2);
      await tap('preview34-chart-more');
      await tap('preview34-chart-paper-journal');
      expect(find.byType(Preview34PaperJournal), findsOneWidget);
      expect(find.textContaining('2.0 @ 101.0'), findsOneWidget);
      quotes.quote = spot(105, 106);
      await tap('preview34-paper-position-1');
      await tap('preview34-paper-confirm-close');
      expect(store.rows.single.kind, LedgerKind.closedTrade);
      expect(store.rows.single.realizedPnl, 8);
      expect(find.textContaining('8.0'), findsOneWidget);
      final paperJournal = find.byType(Preview34PaperJournal);
      expect(vectorIn(paperJournal, Icons.expand_more), findsOneWidget);
      await tester.tap(find.text(ar ? 'مراجعة الدفتر' : 'Reconcile journal'));
      await tester.pumpAndSettle();
      expect(vectorIn(paperJournal, Icons.content_copy), findsOneWidget);
      expect(
          tester
              .widget<AnimatedRotation>(find.ancestor(
                  of: vectorIn(paperJournal, Icons.expand_more),
                  matching: find.byType(AnimatedRotation)))
              .turns,
          .5);
      await capture('closed-local-journal');
      expect(tester.takeException(), isNull);
    });
  }

  test('isolated production SQLite restores one simulated open and close',
      () async {
    sqfliteFfiInit();
    final factory = createDatabaseFactoryFfi(noIsolate: true);
    final scope =
        await Directory.systemTemp.createTemp('tradelab-paper-proof-');
    addTearDown(() async {
      await scope.delete(recursive: true);
    });
    await factory.setDatabasesPath(scope.path);
    final spot =
        tradeSymbols.firstWhere((instrument) => instrument.code == 'BTCUSDT');
    var now = time;
    MarketQuote market(double bid, double ask) => MarketQuote(
          symbol: spot.code,
          source: TradeSource.binance,
          bid: bid,
          ask: ask,
          timestampMs: now,
        );
    final feed = _QuoteProvider(market(100, 101));
    Future<T> start<T>(Future<T> Function(PaperTradeService) work) async {
      final db = SqlitePaperJournalStore(factory: factory);
      final journal = PaperJournalController(store: db);
      try {
        await journal.refresh();
        expect(journal.error, isNull);
        return await work(PaperTradeService(
            quotes: feed, journal: journal, nowMs: () => now));
      } finally {
        await db.close();
        journal.dispose();
      }
    }

    final openedId = await start((service) async {
      expect(await service.deskHalted(), isTrue);
      await service.setDeskHalted(false);
      final expired = await service.prepare(spot);
      now += 61000;
      await expectLater(
        service.open(
            symbol: spot, side: PaperSide.buy, units: 2, prepared: expired),
        throwsStateError,
      );
      expect(service.journal.entries, isEmpty);
      feed.quote = market(100, 101);
      final live = await service.prepare(spot);
      await service.open(
          symbol: spot, side: PaperSide.buy, units: 2, prepared: live);
      await expectLater(
        service.open(
            symbol: spot, side: PaperSide.buy, units: 2, prepared: live),
        throwsStateError,
      );
      return service.journal.entries.single.id;
    });
    now += 85000;
    feed.quote = market(104, 105);
    await start((service) async {
      final open = service.journal.entries.single;
      expect(open.id, openedId);
      expect(open.kind, LedgerKind.openTrade);
      expect(open.entryPrice, 101);
      await service.journal.useAccount('separate-test-account');
      expect(service.journal.entries, isEmpty);
      await service.journal.useAccount(null);
      await service.close(
          position: service.journal.entries.single,
          prepared: await service.prepare(spot));
    });
    await start((service) async {
      final closed = service.journal.entries.single;
      expect(closed.id, openedId);
      expect(closed.kind, LedgerKind.closedTrade);
      expect(closed.exitPrice, 104);
      expect(closed.realizedPnl, 6);
      expect(closed.timestampMs, now);
    });
  });

  test('a closed position cannot be closed twice', () async {
    var now = time;
    final journal = PaperJournalController(store: _Store());
    addTearDown(journal.dispose);
    await journal.useAccount('11');
    final feed = _QuoteProvider(quote(2000, 2000.4));
    final service = PaperTradeService(
      quotes: feed,
      journal: journal,
      nowMs: () => now,
    );
    await service.open(
      symbol: symbol,
      side: PaperSide.buy,
      units: 1,
      prepared: await service.prepare(symbol),
    );
    final open = journal.entries.single;
    now += 1000;
    feed.quote = quote(2001, 2001.2, timestamp: now);
    final prepared = await service.prepare(symbol);
    await service.close(position: open, prepared: prepared);
    await expectLater(
      service.close(position: open, prepared: prepared),
      throwsStateError,
    );
    expect(journal.entries.single.kind, LedgerKind.closedTrade);
  });
}
