part of 'paper_journal_store.dart';

extension _PaperPortfolioDb on SqlitePaperJournalStore {
  Future<List<TradeSymbol>> _openDeskMarketSymbols(
      bool Function() current) async {
    _deskScope(current);
    final rows = await (await _database).query(
      'ledger_entries',
      distinct: true,
      columns: ['symbol'],
      where: 'account_key = ? AND kind = ?',
      whereArgs: [deskPaperAccount, LedgerKind.openTrade.name],
      limit: 8,
    );
    _deskScope(current);
    final codes = rows.map((r) => r['symbol']).toSet();
    return tradeSymbols
        .where((s) =>
            s.source == TradeSource.binance &&
            deskPaperSymbols.contains(s.code) &&
            codes.contains(s.code))
        .toList();
  }

  Future<PaperPortfolioSnapshot> _readPaperPortfolio(
      Map<String, MarketQuote> marks,
      int expectedRevision,
      int Function() clock,
      bool Function() current) async {
    final db = await _database;
    return db.transaction((txn) async {
      _deskScope(current);
      if ((await _deskState(txn)).revision != expectedRevision) {
        // Abort before the high-water observation. The next explicit refresh
        // must obtain its own prices for the new holdings.
        throw StateError('Paper portfolio changed during valuation');
      }
      final rows = await _readLedger(txn, deskPaperAccount,
          limit: deskPaperMaxLedgerRows + 1);
      _deskScope(current);
      final result = await _markVerifiedPortfolio(txn, rows, marks, clock(), includeProtection: true);
      _deskScope(current);
      return result;
    });
  }
}

Future<PaperPortfolioSnapshot> _markVerifiedPortfolio(DatabaseExecutor db,
    List<LedgerEntry> entries, Map<String, MarketQuote> marks, int now,
    {bool includeProtection = false}) async {
  if (entries.length > deskPaperMaxLedgerRows) {
    throw StateError(
        'Paper risk ledger capacity reached; exact valuation unavailable');
  }
  for (final e in entries) {
    e.validate();
    if (e.accountKey != deskPaperAccount || e.timestampMs > now) {
      throw StateError('Paper portfolio clock or scope changed');
    }
  }
  final report = calculateLedgerReport(entries);
  final flow = report.deposits - report.withdrawals;
  if (!flow.isFinite ||
      !report.netProfit.isFinite ||
      !report.closingBalance.isFinite) {
    throw StateError('Invalid realized portfolio');
  }
  // The ledger keeps its original entry time after a partial reduction. Use
  // the durable ticket's update time too, including on the first reopen.
  // Stop/target levels remain display-only and never determine admission.
  final tickets = <int, Map<String,Object?>>{};
  if (entries.any((p)=>p.kind == LedgerKind.openTrade)) {
    final records = await db.query('desk_paper_tickets',
        columns: [
          'position_id', 'symbol', 'updated_at',
          if (includeProtection) ...['stop', 'target', 'trailing_fraction'],
        ],
        where:'state = ? AND position_id IS NOT NULL',
        whereArgs:[DeskPaperState.opened.name], limit:deskPaperMaxLedgerRows+1);
    if (records.length > deskPaperMaxLedgerRows) throw StateError('Ticket capacity');
    for (final row in records) {
      tickets[row['position_id'] as int] = row;
    }
  }
  final holdings = <PaperMarkedPosition>[];
  final missing = <String>{};
  var totalFloating = 0.0;
  var exposure = 0.0;
  for (final pos in entries.where((p) => p.kind == LedgerKind.openTrade)) {
    final code = pos.symbol!;
    final ticket = tickets[pos.id];
    final quote = marks[code];
    final symbol = tradeSymbols
        .where((s) => s.source == TradeSource.binance && s.code == code)
        .firstOrNull;
    double? mark, result;
    if (quote != null &&
        symbol != null &&
        quote.timestampMs >= (pos.openedAtMs ?? pos.timestampMs) &&
        (ticket == null ||
            (ticket['symbol'] == code &&
                quote.timestampMs >= (ticket['updated_at'] as int))) &&
        deskPaperQuoteIsFresh(quote, symbol, now)) {
      final candidate = quote.executionPrice(buy: pos.side == PaperSide.sell);
      final amount = pos.quantity!;
      final notional = candidate * amount;
      final value = (candidate - pos.entryPrice!) *
              amount *
              (pos.side == PaperSide.buy ? 1 : -1) -
          pos.fee;
      if (value.isFinite && notional.isFinite) {
        mark = candidate;
        result = value;
        totalFloating += value;
        exposure += notional;
      }
    }
    if (mark == null) missing.add(code);
    double? level(String key) {
      if (ticket == null || ticket['symbol'] != code) return null;
      final v = ticket[key];
      return v is num && v.isFinite && v > 0 && (key != 'trailing_fraction' || v < 1)
          ? v.toDouble() : null;
    }
    holdings.add(PaperMarkedPosition(
        remainingEntryFee: pos.fee,
        stop: level('stop'),
        target: level('target'),
        trailingFraction: level('trailing_fraction'),
        id: pos.id,
        symbol: code,
        side: pos.side!,
        quantity: pos.quantity!,
        entry: pos.entryPrice!,
        mark: mark,
        unrealized: result));
  }
  if (!totalFloating.isFinite || !exposure.isFinite) {
    throw StateError('Invalid marked portfolio amount');
  }
  final cash = report.closingBalance;
  final equity = missing.isEmpty ? cash + totalFloating : null;
  double? drawdown;
  if (equity != null) {
    final performance = equity - flow;
    if (!equity.isFinite || !performance.isFinite)
      throw StateError('Invalid equity');
    final old = (await db.query('paper_equity_high_water',
            where: 'account_key = ?', whereArgs: [deskPaperAccount], limit: 1))
        .firstOrNull;
    final high = max(
        old == null ? 0.0 : (old['trading_peak'] as num).toDouble(),
        performance);
    final formerTime = old?['observed_at'] as int? ?? now;
    if (now < formerTime)
      throw StateError('Portfolio observation clock regressed');
    drawdown = high - performance;
    if (!drawdown.isFinite) throw StateError('Invalid portfolio drawdown');
    if (old == null || high != old['trading_peak'] || now > formerTime) {
      await db.insert(
          'paper_equity_high_water',
          {
            'account_key': deskPaperAccount,
            'trading_peak': high,
            'observed_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
  final stamp = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
  final day = DateTime.utc(stamp.year, stamp.month, stamp.day);
  return PaperPortfolioSnapshot(
      cash: cash,
      equity: equity,
      realized: report.netProfit,
      dailyRealized: report.dailyPnl[day] ?? 0,
      unrealized: equity == null ? null : totalFloating,
      grossExposure: equity == null ? null : exposure,
      drawdown: drawdown,
      positions: List.unmodifiable(holdings),
      missingSymbols: List.unmodifiable(missing.toList()..sort()),
      asOfMs: now);
}

Future<DeskPaperReason> _riskWithVerifiedMarks(
    DatabaseExecutor db,
    DeskPaperObservation order,
    List<LedgerEntry> entries,
    Map<String, MarketQuote> marks,
    int now) async {
  final preflight =
      deskPaperRisk(order, entries: entries, now: now, halted: false);
  if (preflight != DeskPaperReason.admitted) return preflight;
  final PaperPortfolioSnapshot snapshot;
  try {
    snapshot = await _markVerifiedPortfolio(db, entries, marks, now);
  } on StateError {
    return DeskPaperReason.unavailable;
  } on FormatException {
    return DeskPaperReason.unavailable;
  }
  final equity = snapshot.equity;
  if (equity == null) return DeskPaperReason.unavailable;
  final book = calculateLedgerReport(entries);
  // An imported manual ledger gain cannot raise the size above net virtual funding.
  final capital =
      min(min(equity, book.closingBalance), book.deposits - book.withdrawals);
  if (!capital.isFinite || capital <= 0) return DeskPaperReason.capital;
  if ((snapshot.drawdown ?? 0) >= capital * .08)
    return DeskPaperReason.drawdown;
  if (-snapshot.dailyRealized >= capital * .02)
    return DeskPaperReason.dailyLoss;
  final notional = order.plan.units * order.quote.ask;
  if (notional > capital * .15 ||
      snapshot.grossExposure! + notional > capital * .25) {
    return DeskPaperReason.exposure;
  }
  final loss = order.plan.units *
      (order.quote.ask -
          order.plan.stop +
          (order.quote.ask + order.plan.stop) * deskPaperFeeRate);
  return loss > capital * .01
      ? DeskPaperReason.tradeRisk
      : DeskPaperReason.admitted;
}
