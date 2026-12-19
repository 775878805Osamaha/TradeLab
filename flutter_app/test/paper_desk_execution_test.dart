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
        timestampMs: now + offset,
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
      {bool Function()? current}) async {
    final db = SqlitePaperJournalStore(factory: factory);
    final journal = PaperJournalController(store: db);
    try {
      await journal.refresh();
      return await actions(PaperTradeService(
          quotes: feed,
          journal: journal,
          nowMs: () => feed.now,
          contextCurrent: current));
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
      expect(audit.every((line) => line.policyVersion == 1), isTrue);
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
