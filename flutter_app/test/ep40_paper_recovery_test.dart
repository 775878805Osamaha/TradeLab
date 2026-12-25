import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/paper/paper_desk_execution.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';

import 'paper_desk_execution_test.dart' show TestFeed, btc, eth, plan;

// Hold a captured observation, with its original price and timestamp, until a
// second owner has committed a change. No delays or network requests.
final class _HeldBook implements PaperQuoteProvider {
  _HeldBook(this.feed);
  final TestFeed feed;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    final quote = await feed.fetch(symbol);
    started.complete();
    await release.future;
    return quote;
  }
}

final class _CrossedSymbols implements PaperQuoteProvider {
  _CrossedSymbols(this.feed);
  final TestFeed feed;

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    if (symbol.code == eth.code) throw StateError('Offline fixture');
    return feed.fetch(eth);
  }
}

void main() {
  sqfliteFfiInit();
  late DatabaseFactory factory;
  late TestFeed feed;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('tl-ep40-paper-');
    addTearDown(() => directory.delete(recursive: true));
    factory = createDatabaseFactoryFfi(noIsolate: true);
    await factory.setDatabasesPath(directory.path);
    feed = TestFeed();
  });

  PaperTradeService service(PaperJournalController journal,
          [PaperQuoteProvider? quotes]) =>
      PaperTradeService(
          journal: journal, quotes: quotes ?? feed, nowMs: () => feed.now);

  Future<void> session(Future<void> Function(PaperTradeService) actions) async {
    final db = SqlitePaperJournalStore(factory: factory);
    final journal = PaperJournalController(store: db);
    try {
      await journal.refresh();
      expect(journal.error, isNull);
      await actions(service(journal));
    } finally {
      await db.close();
      journal.dispose();
    }
  }

  Future<void> fund(PaperTradeService desk, {double amount = 5000}) async {
    await desk.journal.add(LedgerEntry(
        id: 0,
        accountKey: deskPaperAccount,
        kind: LedgerKind.deposit,
        amount: amount,
        timestampMs: feed.now));
    await desk.setDeskHalted(false);
  }

  Future<String> open(PaperTradeService desk, TradeSymbol symbol) async {
    final ticket = await desk.commitDesk(await desk.reviewDesk(symbol, plan));
    expect(ticket.state, DeskPaperState.opened);
    return ticket.id;
  }

  test('late marks cannot revalue a reduced position or advance its peak',
      () async {
    late String ticket;
    late int firstReceipt;
    await session((desk) async {
      await fund(desk);
      ticket = await open(desk, btc);
      feed.now += 1000;
      feed.bid = 220;
      feed.ask = 220.05;
      final held = _HeldBook(feed);
      final pending = service(desk.journal, held).paperPortfolio();
      await held.started.future.timeout(const Duration(seconds: 5));
      feed.now += 1000;
      feed.bid = 102;
      feed.ask = 102.05;
      final partial = await desk.reduceDeskPosition(
          ticketId: ticket, operationId: 'slice-a', quantity: .25);
      firstReceipt = partial.closedPositionId;
      expect(partial.remainingQuantity, .75);
      final rejected = expectLater(pending, throwsStateError);
      held.release.complete();
      await rejected;
    });

    await session((desk) async {
      feed.failed = true;
      final prior = await desk.reduceDeskPosition(
          ticketId: ticket, operationId: 'slice-a', quantity: .25);
      expect(prior.closedPositionId, firstReceipt);
      final offline = await desk.paperPortfolio();
      expect(offline.positions.single.quantity, .75);
      expect(offline.grossExposure, isNull);
      expect(offline.realized, closeTo(.4495, 1e-9));
      feed.failed = false;
      feed.now += 1000;
      feed.bid = 104;
      feed.ask = 104.05;
      // Response time and commit time are distinct. A later observation can
      // beat this quote timestamp yet still predate the resulting position.
      feed.offsets[btc.code] = -3;
      final second = await desk.reduceDeskPosition(
          ticketId: ticket, operationId: 'slice-b', quantity: .25);
      expect(second.closedPositionId, isNot(firstReceipt));
      expect(second.remainingQuantity, .5);
      expect(second.fee, closeTo(.051, 1e-9));
    });

    await session((desk) async {
      feed.failed = true;
      final replay = await desk.reduceDeskPosition(
          ticketId: ticket, operationId: 'slice-a', quantity: .25);
      expect(replay.closedPositionId, firstReceipt);
      expect(replay.remainingQuantity, .75); // Original receipt, not live size.
      expect((await desk.deskAudit()).where((e) => e.event == 'partial_exit'),
          hasLength(2));
      expect(desk.journal.entries.where((e) => e.kind == LedgerKind.closedTrade),
          hasLength(2));
      feed.failed = false;
      feed.bid = 200;
      feed.ask = 200.05;
      feed.offsets[btc.code] = -1; // After entry, before the last reduction.
      final stale = await desk.paperPortfolio();
      expect(stale.positions.single.quantity, .5);
      expect(stale.missingSymbols, [btc.code]);
      expect(stale.equity, isNull);
      expect(stale.drawdown, isNull);
      await expectLater(desk.checkDeskExit(ticket), throwsStateError);
      feed.bid = 102;
      feed.ask = 102.05;
      await expectLater(
          desk.reduceDeskPosition(
              ticketId: ticket, operationId: 'slice-c', quantity: .1),
          throwsStateError);
      await expectLater(
          desk.raiseDeskStopToBreakEven(ticketId: ticket, expectedStop: 98),
          throwsStateError);
      await expectLater(
          desk.armDeskTrailingStop(
              ticketId: ticket, expectedStop: 98, fraction: .01),
          throwsStateError);
      expect((await desk.deskHistory()).single.stopPrice, 98);
      expect((await desk.deskAudit()).where((e) => e.event == 'partial_exit'),
          hasLength(2));
      feed.bid = 99.95;
      feed.ask = 100;
      expect((await desk.reviewDesk(eth, plan)).decision.reason,
          DeskPaperReason.unavailable);
      feed.offsets.clear();
      feed.now += 1000;
      feed.bid = 101;
      feed.ask = 101.05;
      final fresh = await desk.paperPortfolio();
      expect(fresh.grossExposure, 50.5);
      expect(fresh.positions.single.remainingEntryFee, closeTo(.05, 1e-9));
      expect(fresh.realized, closeTo(1.3985, 1e-9));
      expect(fresh.unrealized, closeTo(.45, 1e-9));
      expect(fresh.equity, closeTo(5001.8485, 1e-9));
      expect(fresh.drawdown, 0);
    });
  });

  test('two holdings keep their own quote provenance after reconnect', () async {
    await session((desk) async {
      await fund(desk);
      await open(desk, btc);
      await open(desk, eth);
    });
    await session((desk) async {
      final missing =
          await service(desk.journal, _CrossedSymbols(feed)).paperPortfolio();
      expect(missing.missingSymbols, [btc.code, eth.code]);
      expect(missing.grossExposure, isNull);
      expect(missing.positions.every((row) => row.mark == null), isTrue);
      feed.now += 1000;
      feed.bid = 101.25;
      feed.ask = 101.30;
      final current = await desk.paperPortfolio();
      expect(current.positions, hasLength(2));
      expect(current.grossExposure, 202.5);
      expect(current.equity, closeTo(5002.3, 1e-9));
    });
  });

  test('a peer stop and resume retires both a waiting review and manual quote',
      () async {
    await session((desk) async {
      await fund(desk);
      final saved = await desk.prepare(eth);
      final held = _HeldBook(feed);
      final delayed = service(desk.journal, held).reviewDesk(btc, plan);
      await held.started.future.timeout(const Duration(seconds: 5));
      await session((peer) async {
        await peer.setDeskHalted(true);
        await peer.setDeskHalted(false);
      });
      held.release.complete();
      final rejected = await delayed;
      expect(rejected.decision.reason, DeskPaperReason.portfolioChanged);
      expect((await desk.deskHistory()).single.state, DeskPaperState.rejected);
      await expectLater(
          desk.open(symbol: eth, side: PaperSide.buy, units: 1, prepared: saved),
          throwsStateError);
      await desk.journal.refresh();
      expect(desk.journal.entries.single.kind, LedgerKind.deposit);
      await open(desk, btc);
    });
  });

  test('UTC daily loss resets without silently releasing the durable stop',
      () async {
    final midnight = DateTime.utc(2025, 8, 2).millisecondsSinceEpoch;
    feed.now = midnight - 1;
    await session((desk) async {
      await fund(desk, amount: 1000);
      await desk.journal.add(LedgerEntry(
          id: 0,
          accountKey: deskPaperAccount,
          kind: LedgerKind.closedTrade,
          timestampMs: feed.now,
          symbol: btc.code,
          side: PaperSide.buy,
          quantity: 1,
          entryPrice: 130,
          exitPrice: 100));
      expect((await desk.reviewDesk(btc, plan)).decision.reason,
          DeskPaperReason.dailyLoss);
      expect((await desk.paperPortfolio()).dailyRealized, -30);
      expect(await desk.deskHalted(), isTrue);
    });
    feed.now = midnight;
    await session((desk) async {
      final rolled = await desk.paperPortfolio();
      expect(rolled.dailyRealized, 0);
      expect(rolled.realized, -30);
      expect(rolled.cash, 970);
      expect(await desk.deskHalted(), isTrue);
      expect((await desk.reviewDesk(btc, plan)).decision.reason,
          DeskPaperReason.halted);
      final audit = await desk.deskAudit();
      expect(audit.where((e) => e.event == 'circuit_breaker').single.reason,
          'dailyLoss');
      expect(audit.where((e) => e.event == 'kill_disabled'), hasLength(1));
      await desk.setDeskHalted(false);
      expect((await desk.reviewDesk(btc, plan)).decision.state,
          DeskPaperState.reviewed);
    });
  });

  test('corrupt risk revision blocks release and review without new writes',
      () async {
    await session((desk) async {
      await fund(desk);
      await desk.setDeskHalted(true);
    });
    final path =
        '${await factory.getDatabasesPath()}/tradelab_flutter_paper_v1.db';
    final fixture = await factory.openDatabase(path,
        options: OpenDatabaseOptions(singleInstance: false));
    try {
      await fixture.update('desk_paper_state', {'revision': -1},
          where: 'id = 1');
    } finally {
      await fixture.close();
    }
    await session((desk) async {
      await expectLater(desk.deskHalted(), throwsStateError);
      await expectLater(desk.setDeskHalted(false), throwsStateError);
      await expectLater(desk.reviewDesk(btc, plan), throwsStateError);
      expect(await desk.deskHistory(), isEmpty);
      expect((await desk.deskAudit()).first.event, 'kill_enabled');
      expect(desk.journal.entries.single.kind, LedgerKind.deposit);
    });
  });
}
