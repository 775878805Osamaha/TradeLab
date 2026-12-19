import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';

import 'paper_desk_execution_test.dart' show TestFeed, btc, plan;

final class _BlockingFeed extends TestFeed {
  final started = Completer<void>();

  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) {
    started.complete();
    return super.fetch(symbol);
  }
}

void main() {
  sqfliteFfiInit();
  late DatabaseFactory factory;
  late TestFeed feed;
  setUp(() async {
    factory = createDatabaseFactoryFfi(noIsolate: true);
    final dir = await Directory.systemTemp.createTemp('tl-reduce-position-');
    addTearDown(() => dir.delete(recursive: true));
    await factory.setDatabasesPath(dir.path);
    feed = TestFeed();
  });

  Future<T> session<T>(Future<T> Function(PaperTradeService) actions) async {
    final db = SqlitePaperJournalStore(factory: factory);
    final journal = PaperJournalController(store: db);
    try {
      await journal.refresh();
      return await actions(PaperTradeService(
          quotes: feed, journal: journal, nowMs: () => feed.now));
    } finally {
      await db.close();
      journal.dispose();
    }
  }

  Future<String> open(PaperTradeService service) async {
    await service.journal.add(LedgerEntry(
        id: 0,
        accountKey: 'local:guest',
        kind: LedgerKind.deposit,
        timestampMs: feed.now,
        amount: 5000));
    await service.setDeskHalted(false);
    final review = await service.reviewDesk(btc, plan);
    final decision = await service.commitDesk(review);
    expect(decision.positionId, isNotNull);
    return decision.id;
  }

  test('halt permits reduction only; conservative bid and correct split fees',
      () async {
    late String ticket;
    late int id;
    await session((service) async {
      ticket = await open(service);
      await service.setDeskHalted(true);
      feed.now += 1000;
      final result = await Future.wait([
        service.reduceDeskPosition(
            ticketId: ticket, operationId: 'r', quantity: .25),
        service.reduceDeskPosition(
            ticketId: ticket, operationId: 'r', quantity: .25),
      ]);
      id = result.first.closedPositionId;
      expect(result.last.closedPositionId, id);
      expect(result.first.exitPrice, feed.bid);
      expect(result.first.remainingQuantity, .75);
      final retained = service.journal.entries
          .singleWhere((e) => e.kind == LedgerKind.openTrade);
      final close = service.journal.entries
          .singleWhere((e) => e.kind == LedgerKind.closedTrade);
      expect(retained.quantity, .75);
      expect(retained.fee, closeTo(.075, 1e-12));
      expect(close.quantity, .25);
      expect(close.fee, closeTo(.025 + .25 * feed.bid * .001, 1e-12));
      expect(close.openedAtMs, retained.timestampMs);
      expect(await service.deskHalted(), isTrue);
    });
    await session((service) async {
      feed.failed = true;
      final restored = await service.reduceDeskPosition(
          ticketId: ticket, operationId: 'r', quantity: .25);
      expect(restored.closedPositionId, id);
      expect(
          service.journal.entries
              .where((e) => e.kind == LedgerKind.closedTrade),
          hasLength(1));
      await expectLater(
          service.reduceDeskPosition(
              ticketId: ticket, operationId: 'r', quantity: .5),
          throwsStateError);
    });
  });

  test('stale or insufficiently liquid exits do not mutate the journal',
      () async {
    await session((service) async {
      final ticket = await open(service);
      feed.now += 1000;
      feed.offset = -31000;
      Future<DeskPartialExit> reduce(String id, double qty) => service
          .reduceDeskPosition(ticketId: ticket, operationId: id, quantity: qty);
      await expectLater(reduce('stale', .5), throwsStateError);
      feed.offset = 0;
      feed.top = 1;
      await expectLater(reduce('lack', .5), throwsStateError);
      feed.top = 30;
      await expectLater(reduce('all', 1), throwsStateError);
      expect(
          service.journal.entries
              .where((e) => e.kind == LedgerKind.closedTrade),
          isEmpty);
      expect((await reduce('safe', .5)).remainingQuantity, .5);
      await expectLater(reduce('same-quote', .25), throwsStateError);
      feed.now += 1000;
      expect((await reduce('new-quote', .25)).remainingQuantity, .25);
    });
  });

  test('break-even rechecks the confirmation and ledger revision at commit',
      () async {
    await session((service) async {
      final ticket = await open(service);
      final originalStop = (await service.deskHistory()).first.stopPrice;
      expect(originalStop, 98);
      feed.now += 1000;
      await expectLater(
        service.raiseDeskStopToBreakEven(ticketId: ticket, expectedStop: 97),
        throwsStateError,
      );
      Future<void> raced({required bool retire}) async {
        final release = Completer<void>();
        final held = _BlockingFeed()
          ..now = feed.now
          ..bid = 102
          ..ask = 102.05
          ..pending = release.future;
        final scoped = PaperTradeService(
          quotes: held,
          journal: service.journal,
          nowMs: () => held.now,
        );
        var confirmed = true;
        final result = scoped.raiseDeskStopToBreakEven(
          ticketId: ticket,
          expectedStop: originalStop,
          stillConfirmed: () => confirmed,
        );
        final rejected = expectLater(result, throwsStateError);
        await held.started.future.timeout(const Duration(seconds: 5));
        if (retire) {
          confirmed = false;
        } else {
          await service.journal.add(LedgerEntry(
            id: 0,
            accountKey: 'local:guest',
            kind: LedgerKind.deposit,
            timestampMs: feed.now,
            amount: 25,
          ));
        }
        release.complete();
        await rejected;
      }

      await raced(retire: false);
      await raced(retire: true);
      expect((await service.deskHistory()).first.stopPrice, originalStop);
      expect(
          (await service.deskAudit())
              .where((e) => e.event == 'break_even_stop'),
          isEmpty);
    });
  });

  test('break-even tightens a confirmed stop including both fee sides',
      () async {
    await session((service) async {
      final ticket = await open(service);
      await service.setDeskHalted(true);
      feed.now += 1000;
      await expectLater(
          service.raiseDeskStopToBreakEven(ticketId: ticket), throwsStateError);
      feed.bid = 101;
      feed.ask = 101.05;
      final stop = await service.raiseDeskStopToBreakEven(ticketId: ticket);
      expect(stop, closeTo((100 + .1) / .999, 1e-12));
      expect(await service.raiseDeskStopToBreakEven(ticketId: ticket), stop);
      feed.bid = 100.1;
      feed.ask = 100.15;
      feed.now += 1000;
      final closed = await service.checkDeskExit(ticket);
      expect(closed.exitPrice, feed.bid);
      expect(
          service.journal.entries.where((e) => e.kind == LedgerKind.openTrade),
          isEmpty);
    });
  });
}
