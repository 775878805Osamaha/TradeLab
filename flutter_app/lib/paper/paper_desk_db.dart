part of 'paper_journal_store.dart';

Future<void> _installDeskSchema(Database db) async {
  await db.execute('''
    CREATE TABLE desk_paper_state (
      id INTEGER PRIMARY KEY CHECK(id = 1),
      revision INTEGER NOT NULL DEFAULT 0,
      halted INTEGER NOT NULL DEFAULT 1 CHECK(halted IN (0, 1))
    )
  ''');
  await db.insert('desk_paper_state', {'id': 1});
  await db.execute('''
    CREATE TABLE desk_paper_tickets (
      id TEXT PRIMARY KEY, symbol TEXT NOT NULL, state TEXT NOT NULL,
      reason TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
      policy INTEGER NOT NULL, revision INTEGER NOT NULL,
      units REAL, stop REAL, target REAL, bid REAL, ask REAL, quote_at INTEGER,
      position_id INTEGER UNIQUE, entry_price REAL, exit_price REAL,
      review_book_sha256 TEXT, execution_book_sha256 TEXT
    )
  ''');
  await db.execute("""
    CREATE TABLE desk_paper_events (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, ticket_id TEXT,
      event TEXT NOT NULL, reason TEXT NOT NULL, at_ms INTEGER NOT NULL,
      revision INTEGER NOT NULL, policy INTEGER NOT NULL
    )
  """);
  for (final (verb, key) in [
    ('INSERT', 'NEW'),
    ('UPDATE', 'NEW'),
    ('DELETE', 'OLD')
  ]) {
    final condition = verb == 'UPDATE'
        ? "(OLD.account_key = 'local:guest' OR NEW.account_key = 'local:guest')"
        : "$key.account_key = 'local:guest'";
    await db.execute('''
      CREATE TRIGGER desk_paper_ledger_${verb.toLowerCase()}
      AFTER $verb ON ledger_entries WHEN $condition
      BEGIN UPDATE desk_paper_state SET revision = revision + 1 WHERE id = 1; END
    ''');
  }
}

Future<List<LedgerEntry>> _readLedger(DatabaseExecutor db, String account,
    {int? limit}) async {
  final rows = await db.query('ledger_entries',
      where: 'account_key = ?',
      whereArgs: [account],
      orderBy: 'timestamp_ms ASC, id ASC',
      limit: limit);
  return rows
      .map((row) => LedgerEntry(
            id: row['id'] as int,
            accountKey: row['account_key'] as String,
            kind: LedgerKind.values.byName(row['kind'] as String),
            timestampMs: row['timestamp_ms'] as int,
            amount: (row['amount'] as num?)?.toDouble(),
            symbol: row['symbol'] as String?,
            side: row['side'] == null
                ? null
                : PaperSide.values.byName(row['side'] as String),
            quantity: (row['quantity'] as num?)?.toDouble(),
            entryPrice: (row['entry_price'] as num?)?.toDouble(),
            exitPrice: (row['exit_price'] as num?)?.toDouble(),
            fee: (row['fee'] as num).toDouble(),
            openedAtMs: row['opened_at_ms'] as int?,
          ))
      .toList(growable: false);
}

Map<String, Object?> _ledgerWire(LedgerEntry entry) => {
      'account_key': entry.accountKey,
      'kind': entry.kind.name,
      'timestamp_ms': entry.timestampMs,
      'amount': entry.amount,
      'symbol': entry.symbol,
      'side': entry.side?.name,
      'quantity': entry.quantity,
      'entry_price': entry.entryPrice,
      'exit_price': entry.exitPrice,
      'fee': entry.fee,
      'opened_at_ms': entry.openedAtMs,
    };

DeskPaperDecision _deskDecision(Map<String, Object?> row) => DeskPaperDecision(
      id: row['id'] as String,
      symbol: row['symbol'] as String,
      state: DeskPaperState.values.byName(row['state'] as String),
      reason: DeskPaperReason.values.byName(row['reason'] as String),
      createdAtMs: row['created_at'] as int,
      positionId: row['position_id'] as int?,
      entryPrice: (row['entry_price'] as num?)?.toDouble(),
      exitPrice: (row['exit_price'] as num?)?.toDouble(),
      stopPrice: (row['stop'] as num?)?.toDouble(),
      trailingFraction: (row['trailing_fraction'] as num?)?.toDouble(),
      reviewBookSha256: row['review_book_sha256'] as String?,
      executionBookSha256: row['execution_book_sha256'] as String?,
    );

Future<Map<String, Object?>?> _ticket(DatabaseExecutor db, String id) async =>
    (await db.query('desk_paper_tickets',
            where: 'id = ?', whereArgs: [id], limit: 1))
        .firstOrNull;

Future<({bool halted, int revision})> _deskState(DatabaseExecutor db) async {
  final row = (await db.query('desk_paper_state', where: 'id = 1')).single;
  final halted = row['halted'];
  final revision = row['revision'];
  if (halted is! int ||
      (halted != 0 && halted != 1) ||
      revision is! int ||
      revision < 0) {
    throw StateError('Invalid local paper risk state');
  }
  return (halted: halted == 1, revision: revision);
}

Future<void> _deskEvent(
  DatabaseExecutor db, {
  String? ticket,
  required String event,
  required DeskPaperReason reason,
  required int now,
  required int revision,
}) async =>
    db.insert('desk_paper_events', {
      'ticket_id': ticket,
      'event': event,
      'reason': reason.name,
      'at_ms': now,
      'revision': revision,
      'policy': deskPaperPolicyVersion,
    });

Future<void> _latchPaperCircuit(DatabaseExecutor db, DeskPaperReason reason,
    String ticket, int now) async {
  if (reason != DeskPaperReason.dailyLoss && reason != DeskPaperReason.drawdown) return;
  final state = await _deskState(db);
  if (state.halted) return;
  await db.update('desk_paper_state', {
    'halted': 1, 'revision': state.revision + 1,
  }, where: 'id = 1');
  await _deskEvent(db, ticket: ticket, event: 'circuit_breaker',
    reason: reason, now: now, revision: state.revision + 1);
}

void _deskScope(bool Function() current) {
  if (!current()) throw StateError('Retired local paper desk scope');
}

extension _SqlitePaperDesk on SqlitePaperJournalStore {
  // Read before the first asynchronous quote request. A separate Desk window
  // can change the book or toggle the global stop while that request waits.
  Future<int> _deskRevision(bool Function() current) async {
    _deskScope(current);
    final revision = (await _deskState(await _database)).revision;
    _deskScope(current);
    return revision;
  }

  Future<bool> _deskHalted(bool Function() current) async {
    _deskScope(current);
    return (await _deskState(await _database)).halted;
  }

  Future<void> _setDeskHalted(
      bool value, int Function() clock, bool Function() current) async {
    final db = await _database;
    await db.transaction((txn) async {
      _deskScope(current);
      // Toggling invalidates any previously reviewed ticket, even if no
      // position changed. The switch never closes a position implicitly.
      final state = await _deskState(txn);
      _deskScope(current);
      if (state.halted == value) return;
      await txn.update(
          'desk_paper_state',
          {
            'halted': value ? 1 : 0,
            'revision': state.revision + 1,
          },
          where: 'id = 1');
      await _deskEvent(txn,
          event: value ? 'kill_enabled' : 'kill_disabled',
          reason: value ? DeskPaperReason.halted : DeskPaperReason.admitted,
          now: clock(),
          revision: state.revision + 1);
      _deskScope(current);
    });
  }

  Future<List<DeskPaperDecision>> _deskHistory(bool Function() current,
      {required DeskHistoryCursor? before, required int limit}) async {
    _deskScope(current);
    final db = await _database;
    if (limit < 1 || limit > 100) throw const FormatException('Invalid ticket page size');
    final rows = await db.query('desk_paper_tickets',
      where: before == null ? null : '(created_at < ? OR (created_at = ? AND rowid < '
          '(SELECT rowid FROM desk_paper_tickets WHERE id = ? AND created_at = ?)))',
      whereArgs: before == null ? null :
          [before.createdAtMs, before.createdAtMs, before.id, before.createdAtMs],
      orderBy: 'created_at DESC, rowid DESC', limit: limit);
    _deskScope(current);
    return List.unmodifiable(rows.map(_deskDecision));
  }

  Future<List<DeskPaperAuditEvent>> _deskAudit(bool Function() current,
      {required int? beforeSequence, required int limit}) async {
    _deskScope(current);
    if (limit < 1 || limit > 200 || (beforeSequence != null && beforeSequence < 1)) {
      throw const FormatException('Invalid paper audit page');
    }
    final rows = await (await _database).query('desk_paper_events',
      where: beforeSequence == null ? null : 'seq < ?',
      whereArgs: beforeSequence == null ? null : [beforeSequence],
      orderBy: 'seq DESC', limit: limit);
    _deskScope(current);
    return List.unmodifiable(rows.map((row) => (
          sequence: row['seq'] as int,
          ticketId: row['ticket_id'] as String?,
          event: row['event'] as String,
          reason: row['reason'] as String,
          atMs: row['at_ms'] as int,
          revision: row['revision'] as int,
          policyVersion: row['policy'] as int,
        )));
  }

  Future<DeskPaperReview> _reviewDeskTicket(
      String id,
      TradeSymbol symbol,
      DeskPaperObservation? observation,
      Map<String, MarketQuote> marks,
      int expectedRevision,
      int Function() clock,
      bool Function() current) async {
    final db = await _database;
    return db.transaction((txn) async {
      _deskScope(current);
      if (await _ticket(txn, id) != null)
        throw StateError('Duplicate ticket identity');
      final state = await _deskState(txn);
      final ledger = await _readLedger(txn, deskPaperAccount,
          limit: deskPaperMaxLedgerRows + 1);
      _deskScope(current);
      final now = clock();
      final reason = state.halted
          ? DeskPaperReason.halted
          : state.revision != expectedRevision
              ? DeskPaperReason.portfolioChanged
              : observation == null || observation.symbol.code != symbol.code
                  ? DeskPaperReason.unavailable
                  : await _riskWithVerifiedMarks(txn, observation, ledger, marks, now);
      final accepted = reason == DeskPaperReason.admitted;
      final row = <String, Object?>{
        'id': id,
        'symbol': symbol.code,
        'state': accepted
            ? DeskPaperState.reviewed.name
            : DeskPaperState.rejected.name,
        'reason': reason.name,
        'policy': deskPaperPolicyVersion,
        'created_at': now,
        'updated_at': now,
        'revision': state.revision,
        'review_book_sha256': deskPaperBookHash(observation?.quote),
        if (accepted) ...{
          'units': observation!.plan.units,
          'stop': observation.plan.stop,
          'target': observation.plan.target,
          'bid': observation.quote.bid,
          'ask': observation.quote.ask,
          'quote_at': observation.quote.timestampMs,
          'entry_price': observation.quote.ask,
        },
      };
      await txn.insert('desk_paper_tickets', row);
      await _latchPaperCircuit(txn, reason, id, now);
      await _deskEvent(txn,
          ticket: id,
          event: 'review',
          reason: reason,
          now: now,
          revision: state.revision);
      _deskScope(current);
      return (decision: _deskDecision(row), revision: state.revision);
    });
  }

  Future<DeskPaperDecision> _commitDeskTicket(
    String id,
    DeskPaperObservation? order, {
    required DeskPaperObservation original,
    required Map<String, MarketQuote> marks,
    required int revision,
    required int Function() clock,
    required bool Function() current,
  }) async {
    final db = await _database;
    return db.transaction((txn) async {
      _deskScope(current);
      final saved = await _ticket(txn, id);
      if (saved == null)
        throw StateError('A reviewed local ticket is required');
      final prior = _deskDecision(saved);
      if (prior.state != DeskPaperState.reviewed) return prior;
      final status = await _deskState(txn);
      final entries = await _readLedger(txn, deskPaperAccount,
          limit: deskPaperMaxLedgerRows + 1);
      _deskScope(current);
      final now = clock();
      final firstAsk = (saved['ask'] as num).toDouble();
      var reason = DeskPaperReason.admitted;
      if (status.halted) {
        reason = DeskPaperReason.halted;
      } else if (saved['revision'] != revision ||
          revision != status.revision ||
          saved['policy'] != deskPaperPolicyVersion) {
        reason = DeskPaperReason.portfolioChanged;
      } else if (original.symbol.code != prior.symbol ||
          original.plan.units != saved['units'] ||
          original.plan.stop != saved['stop'] ||
          original.plan.target != saved['target'] ||
          original.quote.ask != firstAsk ||
          original.quote.bid != saved['bid'] ||
          original.quote.timestampMs != saved['quote_at'] ||
          deskPaperBookHash(original.quote) != saved['review_book_sha256']) {
        reason = DeskPaperReason.invalidPlan;
      } else if (now < prior.createdAtMs ||
          now - prior.createdAtMs > deskPaperMaxRevisionAgeMs) {
        reason = DeskPaperReason.stale;
      } else if (order == null) {
        reason = DeskPaperReason.unavailable;
      } else if (order.symbol.code != prior.symbol ||
          order.plan.units != saved['units'] ||
          order.plan.stop != saved['stop'] ||
          order.plan.target != saved['target'] ||
          order.plan.side != PaperSide.buy) {
        reason = DeskPaperReason.invalidPlan;
      } else if (!deskPaperQuoteIsFresh(order.quote, order.symbol, now) ||
          order.quote.timestampMs < (saved['quote_at'] as int)) {
        reason = DeskPaperReason.stale;
      } else if ((order.quote.ask - firstAsk).abs() / firstAsk > .002 ||
          (order.quote.bid - (saved['bid'] as num)).abs() / firstAsk > .002) {
        reason = DeskPaperReason.marketChanged;
      } else {
        reason = await _riskWithVerifiedMarks(txn, order, entries, marks, now);
      }
      final accepted = reason == DeskPaperReason.admitted;
      final update = <String, Object?>{
        'state': accepted
            ? DeskPaperState.opened.name
            : DeskPaperState.rejected.name,
        'reason': reason.name,
        'updated_at': now,
        'execution_book_sha256': deskPaperBookHash(order?.quote),
      };
      if (accepted) {
        final entry = LedgerEntry(
            id: 0,
            accountKey: deskPaperAccount,
            kind: LedgerKind.openTrade,
            timestampMs: now,
            openedAtMs: now,
            symbol: order!.symbol.code,
            side: PaperSide.buy,
            quantity: order.plan.units,
            entryPrice: order.quote.ask,
            fee: order.plan.units * order.quote.ask * deskPaperFeeRate);
        entry.validate();
        final position = await txn.insert('ledger_entries', _ledgerWire(entry));
        _deskScope(
            current); // Throwing aborts both writes if the route retired.
        update['position_id'] = position;
        update['entry_price'] = entry.entryPrice;
      }
      await txn.update('desk_paper_tickets', update,
          where: 'id = ?', whereArgs: [id]);
      await _latchPaperCircuit(txn, reason, id, now);
      await _deskEvent(txn,
          ticket: id,
          event: 'commit',
          reason: reason,
          now: now,
          revision: (await _deskState(txn)).revision);
      _deskScope(current);
      return _deskDecision({...saved, ...update});
    });
  }

  Future<DeskPaperDecision> _checkDeskExitTicket(String id, MarketQuote quote,
      TradeSymbol symbol, int Function() clock, bool Function() current) async {
    final db = await _database;
    return db.transaction((txn) async {
      _deskScope(current);
      final row = await _ticket(txn, id);
      if (row == null || row['symbol'] != symbol.code)
        throw StateError('No matching local ticket');
      final prior = _deskDecision(row);
      if (prior.state != DeskPaperState.opened) return prior;
      final position = (await txn.query('ledger_entries',
              where: 'account_key = ? AND id = ?',
              whereArgs: [deskPaperAccount, prior.positionId],
              limit: 1))
          .firstOrNull;
      _deskScope(current);
      if (position == null)
        throw StateError('No matching local paper position');
      final now = clock();
      if (!deskPaperQuoteIsFresh(quote, symbol, now) ||
          now < (position['timestamp_ms'] as int))
        throw StateError('Stale market');
      final manual = position['kind'] == LedgerKind.closedTrade.name;
      if (!manual &&
          (quote.timestampMs < ((position['opened_at_ms'] ?? position['timestamp_ms']) as int) ||
              quote.timestampMs < (row['updated_at'] as int))) {
        throw StateError('Exit quote predates current position');
      }
      final reason = manual
          ? DeskPaperReason.manualClose
          : quote.bid <= (row['stop'] as num)
              ? DeskPaperReason.stop
              : quote.bid >= (row['target'] as num)
                  ? DeskPaperReason.target
                  : null;
      final fraction = prior.trailingFraction;
      if (!manual && fraction != null) {
        final observedAt = row['trailing_quote_at'] as int?;
        if (observedAt == null || quote.timestampMs <= observedAt ||
            now < (row['updated_at'] as int)) {
          throw StateError('New qualified trailing quote required');
        }
        if (reason == null) {
          final candidate = quote.bid * (1 - fraction);
          if (!candidate.isFinite || candidate <= 0 || candidate >= quote.bid) {
            throw StateError('Invalid trailing stop observation');
          }
          final tightens = candidate > prior.stopPrice!;
          final update = <String, Object?>{
            'trailing_quote_at': quote.timestampMs,
            if (tightens) 'stop': candidate,
            if (tightens) 'updated_at': now,
          };
          await txn.update('desk_paper_tickets', update,
              where: 'id = ?', whereArgs: [id]);
          if (tightens) {
            await _deskEvent(txn,
                ticket: id, event: 'trail_step',
                reason: DeskPaperReason.admitted, now: now,
                revision: (await _deskState(txn)).revision);
          }
          _deskScope(current);
          return _deskDecision({...row, ...update});
        }
      }
      if (reason == null) return prior;
      final fill = manual ? position['exit_price'] : quote.bid;
      if (!manual) {
        final qty = (position['quantity'] as num).toDouble();
        final bidUnits = quote.bidUnits;
        if (bidUnits == null ||
            !bidUnits.isFinite ||
            bidUnits <= 0 ||
            qty > bidUnits * .1) {
          throw StateError('Insufficient observed exit volume');
        }
        final fee =
            (position['fee'] as num) + qty * quote.bid * deskPaperFeeRate;
        if (!fee.isFinite) throw StateError('Invalid simulated fee');

        final n = await txn.update(
            'ledger_entries',
            {
              'kind': LedgerKind.closedTrade.name,
              'timestamp_ms': now,
              'exit_price': fill,
              'fee': fee,
            },
            where: 'account_key = ? AND id = ? AND kind = ?',
            whereArgs: [
              deskPaperAccount,
              prior.positionId,
              LedgerKind.openTrade.name
            ]);
        if (n != 1) throw StateError('Position no longer open');
        _deskScope(current);
      }
      final update = <String, Object?>{
        'state': DeskPaperState.closed.name,
        'reason': reason.name,
        'updated_at': now,
        'exit_price': fill
      };
      await txn.update('desk_paper_tickets', update,
          where: 'id = ?', whereArgs: [id]);
      await _deskEvent(txn,
          ticket: id,
          event: 'exit',
          reason: reason,
          now: now,
          revision: (await _deskState(txn)).revision);
      _deskScope(current);
      return _deskDecision({...row, ...update});
    });
  }
}
