import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_paper_journal.dart';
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
    now += 61000;
    feed.quote = quote(2010, 2010.3, timestamp: now);
    await tester.tap(find.byKey(const Key('paper-refresh-verified-quote')));
    await tester.pumpAndSettle();
    expect(find.text('ASK: 2010.3'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '١٫٢٥');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('paper-open-local-position'));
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
