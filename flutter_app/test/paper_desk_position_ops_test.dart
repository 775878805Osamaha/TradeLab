import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/paper/paper_desk_execution.dart';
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

  test('EP38 v3 upgrade retains partial receipts, fees, stop and journal offline',
      () async {
    final fixture = jsonDecode(await File('test/fixtures/ep38_paper_v3.json')
        .readAsString()) as Map<String, dynamic>;
    final file = '${await factory.getDatabasesPath()}/tradelab_flutter_paper_v1.db';
    final legacy = await factory.openDatabase(file,
        options: OpenDatabaseOptions(
            version: 3,
            singleInstance: false,
            onCreate: (db, _) async {
              for (final statement in (fixture['statements'] as List).cast<String>()) {
                await db.execute(statement);
              }
            }));
    const tables = [
      'ledger_entries', 'desk_paper_state', 'desk_paper_tickets',
      'desk_paper_partial_exits', 'desk_paper_events', 'paper_equity_high_water',
      'sqlite_sequence',
    ];
    final snapshot = <String, List<Map<String, Object?>>>{};
    try {
      expect(await legacy.getVersion(), 3);
      for (final table in tables) {
        snapshot[table] = await legacy.query(table, orderBy: 'rowid');
      }
      expect(snapshot['desk_paper_tickets']!.single.containsKey('trailing_fraction'), isFalse);
    } finally {
      await legacy.close();
    }

    feed.failed = true;
    for (var launch = 0; launch < 2; launch++) {
      await session((service) async {
        expect(await service.deskHalted(), isTrue);
        final ticket = (await service.deskHistory()).single;
        expect(ticket.trailingFraction, isNull);
        expect(ticket.stopPrice, 98);
        final receipt = await service.reduceDeskPosition(
            ticketId: ticket.id, operationId: 'slice38', quantity: .25);
        expect(receipt.closedPositionId, 3);
        expect(receipt.fee, .0505);
        expect(receipt.remainingQuantity, .75);
        await expectLater(service.reduceDeskPosition(
            ticketId: ticket.id, operationId: 'slice38', quantity: .5),
            throwsStateError);
        expect(service.journal.entries, hasLength(3));
      });
    }
    final migrated = await factory.openDatabase(file,
        options: OpenDatabaseOptions(singleInstance: false, readOnly: true));
    try {
      expect(await migrated.getVersion(), 4);
      expect((await migrated.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
      for (final table in tables) {
        final original = snapshot[table]!;
        final rows = await migrated.query(table, orderBy: 'rowid');
        if (table == 'desk_paper_tickets') {
          expect(rows.single, {...original.single, 'trailing_fraction': null,
            'trailing_quote_at': null});
        } else {
          expect(rows, original, reason: table);
        }
      }
    } finally {
      await migrated.close();
    }
  });

  test('a recent bid from before entry cannot value, protect or close a position',
      () async {
    await session((service) async {
      final ticket = await open(service);
      feed.now += 1000;
      feed.offset = -1001;
      feed.bid = 106;
      feed.ask = 106.05;
      final stale = await service.paperPortfolio();
      expect(stale.missingSymbols, [btc.code]);
      expect(stale.equity, isNull);
      expect(stale.grossExposure, isNull);
      await expectLater(service.checkDeskExit(ticket), throwsStateError);
      feed.bid = 102;
      feed.ask = 102.05;
      await expectLater(service.armDeskTrailingStop(
          ticketId: ticket, fraction: .01, expectedStop: 98), throwsStateError);
      expect((await service.deskHistory()).single.trailingFraction, isNull);
      expect(service.journal.entries.where((e) => e.kind == LedgerKind.closedTrade), isEmpty);
      feed.offset = 0;
      final fresh = await service.paperPortfolio();
      expect(fresh.grossExposure, 102);
      expect(fresh.drawdown, 0);
      expect(fresh.missingSymbols, isEmpty);
    });
  });

  test('trailing stop survives restart, ratchets only forward and closes once',
      () async {
    late String ticket;
    await session((service) async {
      ticket = await open(service);
      await service.setDeskHalted(true);
      feed.now += 1000;
      feed.bid = 100;
      feed.ask = 100.05;
      expect(await service.armDeskTrailingStop(
          ticketId: ticket, fraction: .01, expectedStop: 98), 99);
      await expectLater(service.checkDeskExit(ticket), throwsStateError);
      expect(await service.deskHalted(), isTrue);
    });
    await session((service) async {
      final persisted = (await service.deskHistory()).single;
      expect(persisted.trailingFraction, .01);
      expect(persisted.stopPrice, 99);
      feed.now += 1000;
      feed.bid = 103;
      feed.ask = 103.05;
      expect((await service.checkDeskExit(ticket)).stopPrice, closeTo(101.97, 1e-9));
      feed.now += 1000;
      feed.bid = 102;
      feed.ask = 102.05;
      expect((await service.checkDeskExit(ticket)).stopPrice, closeTo(101.97, 1e-9));
      feed.offset = -1000;
      feed.bid = 101.5;
      feed.ask = 101.55;
      await expectLater(service.checkDeskExit(ticket), throwsStateError);
      feed.offset = 0;
      feed.now += 1000;
      final result = await Future.wait([
        service.checkDeskExit(ticket),
        service.checkDeskExit(ticket),
      ]);
      expect(result.map((item) => item.reason), everyElement(DeskPaperReason.stop));
      expect(result.map((item) => item.exitPrice), everyElement(101.5));
      expect(service.journal.entries.where((e) => e.kind == LedgerKind.closedTrade),
          hasLength(1));
      expect((await service.deskAudit()).where((e) => e.event == 'trail_step'),
          hasLength(1));
      expect((await service.deskAudit()).where((e) => e.event == 'exit'),
          hasLength(1));
    });
  });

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

  test('partial exit rejects pre-open and retired quotes, retries once after restart',
      () async {
    late String ticket;
    late int closedId;
    await session((service) async {
      ticket = await open(service);
      feed.now += 1000;
      feed.offset = -1001; // Within the age limit, but one ms before entry.
      await expectLater(service.reduceDeskPosition(
          ticketId: ticket, operationId: 'before', quantity: .25), throwsStateError);
      feed.offset = 0;
      final release = Completer<void>();
      final held = _BlockingFeed()
        ..now = feed.now
        ..pending = release.future;
      final delayed = PaperTradeService(
          quotes: held, journal: service.journal, nowMs: () => held.now);
      var epoch = 1;
      final rejected = expectLater(delayed.reduceDeskPosition(
          ticketId: ticket, operationId: 'resume', quantity: .25,
          stillConfirmed: () => epoch == 1), throwsStateError);
      await held.started.future.timeout(const Duration(seconds: 5));
      epoch++;
      release.complete();
      await rejected;
      expect((await service.deskAudit()).where((e) => e.event == 'partial_exit'), isEmpty);
      expect(service.journal.entries.singleWhere(
          (e) => e.kind == LedgerKind.openTrade).quantity, 1);
      final receipt = await service.reduceDeskPosition(
          ticketId: ticket, operationId: 'resume', quantity: .25,
          stillConfirmed: () => epoch == 2);
      closedId = receipt.closedPositionId;
    });
    await session((service) async {
      feed.failed = true;
      final receipt = await service.reduceDeskPosition(
          ticketId: ticket, operationId: 'resume', quantity: .25);
      expect(receipt.closedPositionId, closedId);
      expect((await service.deskAudit()).where((e) => e.event == 'partial_exit'),
          hasLength(1));
      expect(service.journal.entries.singleWhere(
          (e) => e.kind == LedgerKind.openTrade).quantity, .75);
      expect(service.journal.entries.singleWhere(
          (e) => e.kind == LedgerKind.closedTrade).quantity, .25);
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
