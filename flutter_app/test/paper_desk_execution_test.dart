import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/paper/paper_journal_controller.dart';
import 'package:tradelab_flutter/paper/paper_journal_store.dart';
import 'package:tradelab_flutter/paper/paper_ledger.dart';
import 'package:tradelab_flutter/paper/paper_trade_service.dart';

final btc = tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT');
final eth = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
const plan =
    DeskPaperPlan(side: PaperSide.buy, units: 1, stop: 98, target: 104);

class TestFeed implements PaperQuoteProvider {
  int now = 1797707100000;
  int offset = 0;
  final offsets = <String, int>{};
  bool failed = false;
  double bid = 99.95, ask = 100, top = 30;
  Future<void>? pending;
  @override
  Future<MarketQuote> fetch(TradeSymbol symbol) async {
    await pending;
    if (failed) throw const MarketDataException('synthetic disconnect');
    return MarketQuote(
        symbol: symbol.code,
        source: TradeSource.binance,
        bid: bid,
        ask: ask,
        timestampMs: now + (offsets[symbol.code] ?? offset),
        bidUnits: top,
        askUnits: top);
  }
}

void main() {
  sqfliteFfiInit();
  late DatabaseFactory factory;
  late TestFeed feed;
  setUp(() async {
    factory = createDatabaseFactoryFfi(noIsolate: true);
    final dir = await Directory.systemTemp.createTemp('tradelab-paper-desk-');
    addTearDown(() => dir.delete(recursive: true));
    await factory.setDatabasesPath(dir.path);
    feed = TestFeed();
  });

  Future<T> session<T>(Future<T> Function(PaperTradeService) actions,
      {bool Function()? current, int Function()? contextGeneration}) async {
    final db = SqlitePaperJournalStore(factory: factory);
    final journal = PaperJournalController(store: db);
    try {
      await journal.refresh();
      return await actions(PaperTradeService(
          quotes: feed,
          journal: journal,
          nowMs: () => feed.now,
          contextCurrent: current,
          contextGeneration: contextGeneration));
    } finally {
      await db.close();
      journal.dispose();
    }
  }

  Future<void> deposit(PaperTradeService service, {double cash = 5000}) =>
      service.journal.add(LedgerEntry(
          id: 0,
          accountKey: 'local:guest',
          kind: LedgerKind.deposit,
          timestampMs: feed.now,
          amount: cash));

  test('foreground recovery never revives old reviews or delayed writes',
      () async {
    var generation = 0;
    var foreground = true;
    void passThroughBackground() {
      foreground = false;
      generation++;
      foreground = true;
    }

    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);

      final oldReview = await service.reviewDesk(btc, plan);
      expect(oldReview.decision.state, DeskPaperState.reviewed);
      passThroughBackground();
      await expectLater(service.commitDesk(oldReview), throwsStateError);

      final newReview = await service.reviewDesk(btc, plan);
      final gate = Completer<void>();
      feed.pending = gate.future;
      final attempted = service.commitDesk(newReview);
      final rejected = expectLater(attempted, throwsStateError);
      passThroughBackground();
      gate.complete();
      await rejected;
      feed.pending = null;
      expect((await service.deskHistory())
          .where((row) => row.state == DeskPaperState.opened), isEmpty);
      expect(await service.deskHalted(), isFalse);
      final fresh = await service.reviewDesk(btc, plan);
      expect((await service.commitDesk(fresh)).state, DeskPaperState.opened);
      expect(service.journal.entries
          .where((row) => row.kind == LedgerKind.openTrade), hasLength(1));
    }, current: () => foreground, contextGeneration: () => generation);
  });

  test(
      'default halt, accepted/rejected audit, same store restore, no duplicate',
      () async {
    late String ticket;
    late int position;
    await session((service) async {
      expect(await service.deskHalted(), isTrue);
      await deposit(service);
      expect((await service.reviewDesk(btc, plan)).decision.reason,
          DeskPaperReason.halted);
      await service.setDeskHalted(false);
      final review = await service.reviewDesk(btc, plan);
      expect(review.decision.state, DeskPaperState.reviewed);
      ticket = review.decision.id;
      final opened = await Future.wait([
        service.commitDesk(review),
        service.commitDesk(review),
      ]);
      expect(opened.every((row) => row.state == DeskPaperState.opened), isTrue);
      position = opened.first.positionId!;
      expect(opened.last.positionId, position);
      expect(
          service.journal.entries
              .where((row) => row.kind == LedgerKind.openTrade),
          hasLength(1));
    });
    await session((service) async {
      expect(await service.deskHalted(), isFalse);
      expect((await service.deskHistory()).map((row) => row.state),
          [DeskPaperState.opened, DeskPaperState.rejected]);
      expect(
          service.journal.entries.singleWhere((row) => row.id == position).fee,
          closeTo(.1, 1e-9));
      await service
          .setDeskHalted(true); // New entries disabled; verified exits allowed.
      expect(
          (await service.checkDeskExit(ticket)).state, DeskPaperState.opened);
      feed.now += 1000;
      feed.bid = 97;
      feed.ask = 97.03;
      final closed = await Future.wait([
        service.checkDeskExit(ticket),
        service.checkDeskExit(ticket),
      ]);
      expect(
          closed.every((row) =>
              row.reason == DeskPaperReason.stop && row.exitPrice == 97),
          isTrue);
    });
    await session((service) async {
      expect(await service.deskHalted(), isTrue);
      final closed = service.journal.entries
          .where((row) => row.kind == LedgerKind.closedTrade)
          .single;
      expect(closed.id, position);
      expect(closed.realizedPnl, closeTo(-3.197, 1e-9));
      expect((await service.deskHistory()).first.state, DeskPaperState.closed);
      final audit = await service.deskAudit();
      expect(audit.map((line) => line.event), [
        'exit',
        'kill_enabled',
        'commit',
        'review',
        'kill_disabled',
        'review',
      ]);
      expect(
          audit.where((line) => line.ticketId == ticket).map((e) => e.reason),
          ['stop', 'admitted', 'admitted']);
      expect(audit.every((line) => line.policyVersion == 2), isTrue);
    });
  });

  test('concurrent distinct reviews do not share stale portfolio authority',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final a = await service.reviewDesk(btc, plan);
      final b = await service.reviewDesk(eth, plan);
      final decisions =
          await Future.wait([service.commitDesk(a), service.commitDesk(b)]);
      expect(decisions.where((row) => row.state == DeskPaperState.opened),
          hasLength(1));
      expect(
          decisions
              .where((row) => row.reason == DeskPaperReason.portfolioChanged),
          hasLength(1));
      expect(
          service.journal.entries
              .where((row) => row.kind == LedgerKind.openTrade),
          hasLength(1));
    });
  });

  test(
      'deposit, switch, expired data, lost connection, quote movement deny entries',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final cash = await service.reviewDesk(btc, plan);
      await deposit(service, cash: 1);
      expect((await service.commitDesk(cash)).reason,
          DeskPaperReason.portfolioChanged);
      final switched = await service.reviewDesk(btc, plan);
      await service.setDeskHalted(true);
      await service.setDeskHalted(false);
      expect((await service.commitDesk(switched)).reason,
          DeskPaperReason.portfolioChanged);
      final timed = await service.reviewDesk(btc, plan);
      feed.now += 30001;
      expect((await service.commitDesk(timed)).reason, DeskPaperReason.stale);
      feed.offset = -31000;
      expect((await service.reviewDesk(btc, plan)).decision.reason,
          DeskPaperReason.stale);
      feed.offset = 0;
      final old = await service.reviewDesk(btc, plan);
      feed.bid += 1;
      feed.ask += 1;
      expect((await service.commitDesk(old)).reason,
          DeskPaperReason.marketChanged);
      final net = await service.reviewDesk(btc, plan);
      feed.failed = true;
      expect(
          (await service.commitDesk(net)).reason, DeskPaperReason.unavailable);
      expect(
          service.journal.entries
              .where((row) => row.kind == LedgerKind.openTrade),
          isEmpty);
    });
  });

  test(
      'a foreign app issuer, lost route, or cTrader account has no paper Desk lease',
      () async {
    var current = true;
    await session(current: () => current, (service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final review = await service.reviewDesk(btc, plan);
      final other = PaperTradeService(
          quotes: feed, journal: service.journal, nowMs: () => feed.now);
      await expectLater(other.commitDesk(review), throwsStateError);
      final pending = Completer<void>();
      feed.pending = pending.future;
      final commit = service.commitDesk(review);
      current = false;
      pending.complete();
      await expectLater(commit, throwsStateError);
      current = true;
      await service.journal.useAccount('already-read-only-test');
      await expectLater(() => service.deskHistory(), throwsStateError);
      expect(service.journal.entries, isEmpty);
    });
  });

  test(
      'book, cash, direction, bracket, exposure, and drawdown veto independently',
      () async {
    await session((service) async {
      await service.setDeskHalted(false);
      Future<DeskPaperReason> reason([DeskPaperPlan selected = plan]) async =>
          (await service.reviewDesk(btc, selected)).decision.reason;
      expect(await reason(), DeskPaperReason.capital);
      await deposit(service, cash: 1000);
      expect(
          await reason(const DeskPaperPlan(
              side: PaperSide.sell, units: 1, stop: 98, target: 104)),
          DeskPaperReason.invalidPlan);
      feed.top = 9;
      expect(await reason(), DeskPaperReason.liquidity);
      feed.top = 30;
      feed.bid = 99.70;
      expect(await reason(), DeskPaperReason.spread);
      feed.bid = 99.95;
      expect(
          await reason(const DeskPaperPlan(
              side: PaperSide.buy, units: 2, stop: 99, target: 104)),
          DeskPaperReason.exposure);
      expect(
          await reason(const DeskPaperPlan(
              side: PaperSide.buy, units: 1, stop: 75, target: 104)),
          DeskPaperReason.tradeRisk);
      await service.journal.add(LedgerEntry(
          id: 0,
          accountKey: 'local:guest',
          kind: LedgerKind.closedTrade,
          timestampMs: feed.now,
          openedAtMs: feed.now,
          symbol: btc.code,
          side: PaperSide.buy,
          quantity: 1,
          entryPrice: 130,
          exitPrice: 100));
      expect(await reason(), DeskPaperReason.dailyLoss);
      expect(await service.deskHalted(), isTrue);
      expect(
          (await service.deskAudit()).any(
              (e) => e.event == 'circuit_breaker' && e.reason == 'dailyLoss'),
          isTrue);
      expect(await reason(), DeskPaperReason.halted);
      await service.setDeskHalted(false);
      feed.now += const Duration(days: 1).inMilliseconds;
      await service.journal.add(LedgerEntry(
          id: 0,
          accountKey: 'local:guest',
          kind: LedgerKind.closedTrade,
          timestampMs: feed.now - const Duration(days: 1).inMilliseconds,
          symbol: btc.code,
          side: PaperSide.buy,
          quantity: 1,
          entryPrice: 210,
          exitPrice: 100));
      expect(await reason(), DeskPaperReason.drawdown);
    });
  });

  test('existing human close reconciles Desk audit and cannot erase its ledger',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final review = await service.reviewDesk(btc, plan);
      expect(
          review.decision.reviewBookSha256, matches(RegExp(r'^[a-f0-9]{64}$')));
      feed.now += 1000;
      final order = await service.commitDesk(review);
      expect(order.executionBookSha256, isNot(order.reviewBookSha256));
      final position =
          service.journal.entries.singleWhere((e) => e.id == order.positionId);
      await expectLater(service.journal.delete(position.id), throwsStateError);
      await service.setDeskHalted(true);
      feed.now += 1000;
      feed.bid = 102;
      feed.ask = 102.03;
      await service.close(
          position: position, prepared: await service.prepare(btc));
      final ticket = (await service.deskHistory()).single;
      expect((ticket.state, ticket.reason, ticket.exitPrice),
          (DeskPaperState.closed, DeskPaperReason.manualClose, 102.0));
      expect(ticket.executionBookSha256, order.executionBookSha256);
      final close =
          service.journal.entries.singleWhere((e) => e.id == position.id);
      expect(close.realizedPnl, closeTo(1.798, 1e-9));
      expect((await service.deskAudit()).first.event, 'exit');
    });
  });

  test(
      'v1 balances migrate and a second route closing never closes the first handle',
      () async {
    final legacy = await factory.openDatabase(
      '${await factory.getDatabasesPath()}/tradelab_flutter_paper_v1.db',
      options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''
          CREATE TABLE ledger_entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_key TEXT NOT NULL, kind TEXT NOT NULL, timestamp_ms INTEGER NOT NULL,
            amount REAL, symbol TEXT, side TEXT, quantity REAL, entry_price REAL,
            exit_price REAL, fee REAL NOT NULL DEFAULT 0, opened_at_ms INTEGER
          )
        ''');
            await db.insert('ledger_entries', {
              'account_key': 'local:guest',
              'kind': 'deposit',
              'timestamp_ms': feed.now,
              'amount': 1000
            });
          }),
    );
    await legacy.close();
    await session((first) async {
      expect(first.journal.entries.single.amount, 1000);
      expect(await first.deskHalted(), isTrue);
      await session((second) async {
        expect(second.journal.entries.single.amount, 1000);
        await second.setDeskHalted(false);
      });
      expect(await first.deskHalted(), isFalse);
      await first.journal.refresh();
      expect(first.journal.entries.single.amount, 1000);
    });
  });

  test(
      'real provider contract pins public L1, forbids redirects and rejects stale date',
      () async {
    const data = {
      'symbol': 'BTCUSDT',
      'bidPrice': '101.12',
      'askPrice': '101.13',
      'bidQty': '3.5',
      'askQty': '2.5'
    };
    var headers = {
      'date': HttpDate.format(
          DateTime.fromMillisecondsSinceEpoch(feed.now, isUtc: true))
    };
    final api = MarketApi(client: MockClient((req) async {
      expect(req.url.host, 'data-api.binance.vision');
      expect(req.url.path, '/api/v3/ticker/bookTicker');
      expect(req.method, 'GET');
      expect(req.followRedirects, isFalse);
      expect(req.headers.containsKey('Authorization'), isFalse);
      return http.Response(jsonEncode(data), 200, headers: headers);
    }));
    addTearDown(api.close);
    final quote = await api.binanceDeskQuote(btc.code, clock: () => feed.now);
    expect((quote.bid, quote.ask, quote.bidUnits, quote.askUnits),
        (101.12, 101.13, 3.5, 2.5));
    headers = {...headers, 'age': '60'};
    await expectLater(api.binanceDeskQuote(btc.code, clock: () => feed.now),
        throwsA(isA<MarketDataException>()));
    headers = {};
    await expectLater(api.binanceDeskQuote(btc.code, clock: () => feed.now),
        throwsA(isA<MarketDataException>()));
  });
  test(
      'global switch fences manual, Desk and typed/untyped ledger paths across sessions',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final opened =
          await service.commitDesk(await service.reviewDesk(btc, plan));
      final entry =
          service.journal.entries.singleWhere((e) => e.id == opened.positionId);
      final prepared = await service.prepare(eth);
      await session((peer) => peer.setDeskHalted(true));
      await expectLater(
        service.open(
            symbol: eth, side: PaperSide.buy, units: 1, prepared: prepared),
        throwsA(isA<PaperEmergencyStop>()),
      );
      await expectLater(
          service.open(
              symbol: eth,
              side: PaperSide.buy,
              units: 1,
              prepared: await service.prepare(eth)),
          throwsA(isA<PaperEmergencyStop>()));
      expect((await service.reviewDesk(eth, plan)).decision.reason,
          DeskPaperReason.halted);
      await expectLater(
          service.journal.deskStore!.add(LedgerEntry(
            id: 0,
            kind: LedgerKind.openTrade,
            accountKey: service.journal.accountKey,
            timestampMs: feed.now,
            symbol: eth.code,
            side: PaperSide.buy,
            quantity: 1,
            entryPrice: 100,
          )),
          throwsStateError);
      // The same switch applies to the distinct, purely local read-only-linked paper book.
      await service.journal.useAccount('fixture-read-only-account');
      await expectLater(
          service.open(
              symbol: eth,
              side: PaperSide.buy,
              units: 1,
              prepared: await service.prepare(eth)),
          throwsA(isA<PaperEmergencyStop>()));
      await service.journal.useAccount(null);
      await service.close(
          position: entry, prepared: await service.prepare(btc));
      expect(
          service.journal.entries.where((e) => e.kind == LedgerKind.openTrade),
          isEmpty);
      expect(
          service.journal.entries
              .where((e) => e.kind == LedgerKind.closedTrade),
          hasLength(1));
    });
    await session((service) async {
      expect(await service.deskHalted(), isTrue);
      expect(
          service.journal.entries
              .where((e) => e.kind == LedgerKind.closedTrade),
          hasLength(1));
    });
  });

  test(
      'fresh bid marks, costs, persisted cashflow-neutral high water, stale-mark veto',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final opened =
          await service.commitDesk(await service.reviewDesk(btc, plan));
      expect(opened.state, DeskPaperState.opened);
      feed.now += 1000;
      feed.bid = 120;
      feed.ask = 120.05;
      final peak = await service.paperPortfolio();
      expect(peak.realized, 0);
      expect(peak.unrealized, closeTo(19.9, .0001));
      expect(peak.equity, closeTo(5019.9, .0001));
      expect(peak.grossExposure, 120);
      expect(peak.drawdown, 0);
    });
    await session((service) async {
      feed.now += 1000;
      feed.bid = 100;
      feed.ask = 100.05;
      await deposit(service, cash: 200);
      final down = await service.paperPortfolio();
      expect(down.equity, closeTo(5199.9, .0001));
      expect(down.drawdown, closeTo(20, .0001));
      feed.offset = -31000;
      final stale = await service.paperPortfolio();
      expect(stale.positions.single.mark, isNull);
      expect(stale.missingSymbols, [btc.code]);
      expect(stale.equity, isNull);
      expect(stale.drawdown, isNull);
      expect(stale.grossExposure, isNull);
    });
  });

  test(
      'fresh candidate is rejected if a separate held market lost its valid mark',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      expect(
          (await service.commitDesk(await service.reviewDesk(btc, plan))).state,
          DeskPaperState.opened);
      feed.now += 1000;
      final prior = await service.reviewDesk(eth, plan);
      expect(prior.decision.state, DeskPaperState.reviewed);
      feed.offsets[btc.code] = -31000;
      expect((await service.commitDesk(prior)).reason,
          DeskPaperReason.unavailable);
      expect((await service.reviewDesk(eth, plan)).decision.reason,
          DeskPaperReason.unavailable);
      expect(
          service.journal.entries.where((e) => e.kind == LedgerKind.openTrade),
          hasLength(1));
    });
  });

  test('model and report values are not an app-issued entry capability',
      () async {
    await session((service) async {
      await deposit(service);
      await service.setDeskHalted(false);
      final planned = await service.reviewDesk(btc, plan);
      expect(planned.decision.state, DeskPaperState.reviewed);
      final dynamic publicReport = <String, Object>{
        'id': planned.decision.id,
        'state': 'reviewed',
        'approved': true,
      };
      await expectLater(() => (service as dynamic).commitDesk(publicReport),
          throwsA(isA<TypeError>()));
      expect(
          service.journal.entries.where((e) => e.kind == LedgerKind.openTrade),
          isEmpty);
    });
  });

  test('paged tickets and immutable audit scan ties without dropping rows',
      () async {
    await session((service) async {
      for (var i = 0; i < 53; i++) {
        await service.reviewDesk(btc, plan);
      }
      final tickets = <DeskPaperDecision>[];
      DeskHistoryCursor? cursor;
      for (;;) {
        final page = await service.deskHistory(before: cursor, limit: 20);
        if (page.isEmpty) break;
        tickets.addAll(page);
        cursor = DeskHistoryCursor(page.last.createdAtMs, page.last.id);
      }
      expect(tickets, hasLength(53));
      expect(tickets.map((row) => row.id).toSet(), hasLength(53));
      expect(tickets.every((d) => d.state == DeskPaperState.rejected), isTrue);
      final a = await service.deskAudit(limit: 40);
      final b =
          await service.deskAudit(limit: 40, beforeSequence: a.last.sequence);
      expect(a.length + b.length, 53);
      expect(a.last.sequence, greaterThan(b.first.sequence));
    });
  });

  test('optional Linux proof queries official public BTC and ETH books only',
      () async {
    final api = MarketApi();
    addTearDown(api.close);
    for (final symbol in [btc, eth]) {
      final quote = await api.binanceDeskQuote(symbol.code);
      expect(quote.symbol, symbol.code);
      expect(quote.ask, greaterThanOrEqualTo(quote.bid));
      expect(quote.bidUnits, greaterThan(0));
      expect(quote.askUnits, greaterThan(0));
      stdout.writeln(jsonEncode({
        'origin': 'https://data-api.binance.vision/api/v3/ticker/bookTicker',
        'symbol': quote.symbol,
        'bid': quote.bid,
        'ask': quote.ask,
        'bidUnits': quote.bidUnits,
        'askUnits': quote.askUnits,
        'serverObservationUtc':
            DateTime.fromMillisecondsSinceEpoch(quote.timestampMs, isUtc: true)
                .toIso8601String(),
        'paperOrders': 0,
        'credentialRequired': false,
      }));
    }
  }, skip: Platform.environment['TRADELAB_DESK_PUBLIC_PROBE'] != '1');
}
