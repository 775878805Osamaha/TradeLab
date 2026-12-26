part of 'paper_journal_store.dart';

/// A durable receipt for an explicitly requested simulated reduction.
final class DeskPartialExit {
  const DeskPartialExit._(
      this.ticketId,
      this.operationId,
      this.closedPositionId,
      this.quantity,
      this.remainingQuantity,
      this.exitPrice,
      this.fee,
      this.createdAtMs);

  final String ticketId;
  final String operationId;
  final int closedPositionId;
  final double quantity;
  final double remainingQuantity;
  final double exitPrice;

  /// The realized slice of entry fees plus simulated exit fees.
  final double fee;
  final int createdAtMs;
}

Future<void> _installDeskPositionSchema(Database db) async {
  await db.execute('''
    CREATE TABLE desk_paper_partial_exits (
      operation_id TEXT PRIMARY KEY,
      ticket_id TEXT NOT NULL,
      closed_position_id INTEGER NOT NULL UNIQUE,
      quantity REAL NOT NULL,
      remaining_quantity REAL NOT NULL,
      exit_price REAL NOT NULL,
      fee REAL NOT NULL,
      quote_at INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''');
  await db.execute('CREATE INDEX desk_partial_ticket '
      'ON desk_paper_partial_exits(ticket_id, quote_at)');
  await db.execute("""
    CREATE TRIGGER desk_partial_retain_closed_trade
    BEFORE DELETE ON ledger_entries
    WHEN EXISTS (SELECT 1 FROM desk_paper_partial_exits
                 WHERE closed_position_id = OLD.id)
    BEGIN SELECT RAISE(ABORT, 'desk exit receipt retains trade'); END
  """);
}

Future<DeskPartialExit?> _lookupPartialExit(DatabaseExecutor db,
    String ticketId, String operationId, double quantity) async {
  final rows = await db.query('desk_paper_partial_exits',
      where: 'operation_id = ?', whereArgs: [operationId]);
  if (rows.isEmpty) return null;
  final row = rows.single;
  if (row['ticket_id'] != ticketId || row['quantity'] != quantity) {
    throw StateError('Partial exit operation ID is already in use');
  }
  return DeskPartialExit._(
    ticketId,
    operationId,
    row['closed_position_id'] as int,
    quantity,
    (row['remaining_quantity'] as num).toDouble(),
    (row['exit_price'] as num).toDouble(),
    (row['fee'] as num).toDouble(),
    row['created_at'] as int,
  );
}

extension PaperDeskPositionOps on PaperTradeService {
  /// Reduces a local Desk long only. This is an explicit user operation, not
  /// authorization for a model, scheduler, or external trading venue.
  /// Keep [operationId] stable across retries of the same confirmed request.
  Future<DeskPartialExit> reduceDeskPosition({
    required String ticketId,
    required String operationId,
    required double quantity,
    bool Function()? stillConfirmed,
  }) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(operationId) ||
        !quantity.isFinite ||
        quantity <= 0) {
      throw ArgumentError('Invalid partial exit operation');
    }
    final scope = _captureDeskScope();
    bool current() => scope() && (stillConfirmed?.call() ?? true);
    final store = _requireDesk(current);
    final db = await store._database;
    final prior = await _lookupPartialExit(db, ticketId, operationId, quantity);
    _deskScope(current);
    if (prior != null) {
      // A previous commit may have completed as its screen was suspended.
      await journal.refresh();
      _deskScope(current);
      return prior;
    }
    final ticket = await _ticket(db, ticketId);
    _deskScope(current);
    if (ticket == null ||
        _deskDecision(ticket).state != DeskPaperState.opened) {
      throw StateError('No matching open Desk ticket');
    }
    final symbol = tradeSymbols.firstWhere((s) =>
        s.code == ticket['symbol'] &&
        s.source == TradeSource.binance &&
        deskPaperSymbols.contains(s.code));
    final quote = await quotes.fetch(symbol);
    _deskScope(current);
    final receipt = await db.transaction((txn) async {
      _deskScope(current);
      final persisted =
          await _lookupPartialExit(txn, ticketId, operationId, quantity);
      _deskScope(current);
      if (persisted != null) return persisted;
      final latest = await _ticket(txn, ticketId);
      if (latest == null ||
          latest['symbol'] != symbol.code ||
          _deskDecision(latest).state != DeskPaperState.opened) {
        throw StateError('No matching open Desk ticket');
      }
      final id = _deskDecision(latest).positionId;
      final position = (await txn.query('ledger_entries',
              where: 'account_key = ? AND id = ? AND kind = ?',
              whereArgs: [deskPaperAccount, id, LedgerKind.openTrade.name],
              limit: 1))
          .firstOrNull;
      if (position == null ||
          position['side'] != PaperSide.buy.name ||
          position['symbol'] != symbol.code) {
        throw StateError('No matching open Desk long');
      }
      final previous = await txn.query('desk_paper_partial_exits',
          columns: ['quote_at'],
          where: 'ticket_id = ?',
          whereArgs: [ticketId],
          orderBy: 'quote_at DESC',
          limit: 1);
      _deskScope(current);
      final now = _nowMs();
      final trailingQuoteAt = latest['trailing_quote_at'] as int?;
      final openedAt = (position['opened_at_ms'] ?? position['timestamp_ms']) as int;
      if (!deskPaperQuoteIsFresh(quote, symbol, now) ||
          quote.timestampMs < openedAt ||
          quote.timestampMs < (latest['updated_at'] as int) ||
          (trailingQuoteAt != null && quote.timestampMs <= trailingQuoteAt) ||
          (previous.isNotEmpty &&
              quote.timestampMs <= (previous.single['quote_at'] as int))) {
        throw StateError('New qualified exit quote required');
      }
      final displayed = quote.bidUnits;
      if (displayed == null ||
          !displayed.isFinite ||
          displayed <= 0 ||
          quantity > displayed * .1) {
        throw StateError('Insufficient observed exit volume');
      }
      final units = (position['quantity'] as num).toDouble();
      final remaining = units - quantity;
      if (!units.isFinite || remaining <= 0 || remaining >= units) {
        throw StateError('Partial exit must leave a smaller open position');
      }
      final entryFee = (position['fee'] as num).toDouble();
      final sliceFee = entryFee * (quantity / units);
      final fee = sliceFee + quantity * quote.bid * deskPaperFeeRate;
      if (!fee.isFinite || !entryFee.isFinite || entryFee < 0) {
        throw StateError('Invalid simulated fee');
      }
      final updated = await txn.update(
          'ledger_entries',
          {
            'quantity': remaining,
            'fee': entryFee - sliceFee,
          },
          where: 'account_key = ? AND id = ? AND kind = ?',
          whereArgs: [deskPaperAccount, id, LedgerKind.openTrade.name]);
      if (updated != 1) throw StateError('Position no longer open');
      final closedId = await txn.insert('ledger_entries', {
        'account_key': deskPaperAccount,
        'kind': LedgerKind.closedTrade.name,
        'timestamp_ms': now,
        'symbol': symbol.code,
        'side': PaperSide.buy.name,
        'quantity': quantity,
        'entry_price': position['entry_price'],
        'exit_price': quote.bid,
        'fee': fee,
        'opened_at_ms': position['opened_at_ms'] ?? position['timestamp_ms'],
      });
      await txn.insert('desk_paper_partial_exits', {
        'operation_id': operationId,
        'ticket_id': ticketId,
        'closed_position_id': closedId,
        'quantity': quantity,
        'remaining_quantity': remaining,
        'exit_price': quote.bid,
        'fee': fee,
        'quote_at': quote.timestampMs,
        'created_at': now,
      });
      await txn.update('desk_paper_tickets', {
        'updated_at': now,
        if (trailingQuoteAt != null) 'trailing_quote_at': quote.timestampMs,
      }, where: 'id = ?', whereArgs: [ticketId]);
      await _deskEvent(txn,
          ticket: ticketId,
          event: 'partial_exit',
          reason: DeskPaperReason.manualClose,
          now: now,
          revision: (await _deskState(txn)).revision);
      _deskScope(current);
      return DeskPartialExit._(ticketId, operationId, closedId, quantity,
          remaining, quote.bid, fee, now);
    });
    if (current()) await journal.refresh();
    return receipt;
  }

  /// Moves an existing local Desk long's stop upward to the price at which
  /// estimated net proceeds equal its retained cost including entry fees.
  /// This adjusts a trigger, not a guaranteed exit price. It needs an explicit
  /// owner action and never opens or increases a position.
  Future<double> raiseDeskStopToBreakEven({
    required String ticketId,
    double? expectedStop,
    bool Function()? stillConfirmed,
  }) =>
      _tightenDeskStop(ticketId: ticketId, expectedStop: expectedStop,
          stillConfirmed: stillConfirmed);

  /// Enables a persistent ratchet for an existing local simulated long. It is
  /// evaluated only when the user checks the stop and target; no worker trades
  /// in the background. The existing stop never widens.
  Future<double> armDeskTrailingStop({
    required String ticketId,
    required double fraction,
    required double expectedStop,
    bool Function()? stillConfirmed,
  }) {
    if (!fraction.isFinite || fraction <= 0 || fraction >= 1) {
      throw ArgumentError('Invalid trailing distance');
    }
    return _tightenDeskStop(ticketId: ticketId, expectedStop: expectedStop,
        stillConfirmed: stillConfirmed, trailing: fraction);
  }

  Future<double> _tightenDeskStop({
    required String ticketId,
    required double? expectedStop,
    required bool Function()? stillConfirmed,
    double? trailing,
  }) async {
    final scope = _captureDeskScope();
    bool current() => scope() && (stillConfirmed?.call() ?? true);
    final store = _requireDesk(current);
    final db = await store._database;
    final baseline = await db.transaction((txn) async {
      _deskScope(current);
      final ticket = await _ticket(txn, ticketId);
      return (ticket: ticket, revision: (await _deskState(txn)).revision);
    });
    final initial = baseline.ticket;
    _deskScope(current);
    if (initial == null ||
        _deskDecision(initial).state != DeskPaperState.opened ||
        (expectedStop != null &&
            _deskDecision(initial).stopPrice != expectedStop)) {
      throw StateError('No matching open Desk ticket');
    }
    final symbol = tradeSymbols.firstWhere((s) =>
        s.code == initial['symbol'] &&
        s.source == TradeSource.binance &&
        deskPaperSymbols.contains(s.code));
    final quote = await quotes.fetch(symbol);
    return db.transaction((txn) async {
      _deskScope(current);
      final ticket = await _ticket(txn, ticketId);
      final state = await _deskState(txn);
      _deskScope(current);
      if (state.revision != baseline.revision ||
          ticket?['stop'] != initial['stop'] ||
          ticket?['updated_at'] != initial['updated_at'] ||
          ticket?['trailing_fraction'] != initial['trailing_fraction'] ||
          ticket?['trailing_quote_at'] != initial['trailing_quote_at']) {
        throw StateError('Desk position changed during stop review');
      }
      if (ticket == null ||
          ticket['symbol'] != symbol.code ||
          _deskDecision(ticket).state != DeskPaperState.opened) {
        throw StateError('No matching open Desk ticket');
      }
      final position = (await txn.query('ledger_entries',
              where: 'account_key = ? AND id = ? AND kind = ?',
              whereArgs: [
                deskPaperAccount,
                _deskDecision(ticket).positionId,
                LedgerKind.openTrade.name
              ],
              limit: 1))
          .firstOrNull;
      _deskScope(current);
      final now = _nowMs();
      if (!deskPaperQuoteIsFresh(quote, symbol, now) ||
          quote.timestampMs < (ticket['updated_at'] as int)) {
        throw StateError('New qualified break-even quote required');
      }
      if (position == null ||
          position['side'] != PaperSide.buy.name ||
          position['symbol'] != symbol.code) {
        throw StateError('No matching open Desk long');
      }
      if (quote.timestampMs < ((position['opened_at_ms'] ?? position['timestamp_ms']) as int)) {
        throw StateError('Protection quote predates position');
      }
      final qty = (position['quantity'] as num).toDouble();
      final entry = (position['entry_price'] as num).toDouble();
      final fee = (position['fee'] as num).toDouble();
      final currentStop = (ticket['stop'] as num).toDouble();
      final previousTrail = ticket['trailing_quote_at'] as int?;
      if (previousTrail != null && quote.timestampMs <= previousTrail) {
        throw StateError('New qualified trailing quote required');
      }
      final stop = trailing == null
          ? (entry + fee / qty) / (1 - deskPaperFeeRate)
          : max(currentStop, quote.bid * (1 - trailing));
      final target = (ticket['target'] as num).toDouble();
      if (!qty.isFinite ||
          qty <= 0 ||
          !entry.isFinite ||
          entry <= 0 ||
          !fee.isFinite ||
          fee < 0 ||
          !stop.isFinite ||
          stop <= 0 ||
          !currentStop.isFinite ||
          currentStop <= 0 ||
          !target.isFinite ||
          quote.bid >= target ||
          stop >= target ||
          stop >= quote.bid ||
          stop < currentStop) {
        throw StateError('Stop cannot tighten safely at this quote');
      }
      if (currentStop == stop && trailing == null) return stop;
      await txn.update('desk_paper_tickets', {
        'stop': stop, 'updated_at': now,
        if (trailing != null) 'trailing_fraction': trailing,
        if (trailing != null || previousTrail != null)
          'trailing_quote_at': quote.timestampMs,
      },
          where: 'id = ?', whereArgs: [ticketId]);
      await _deskEvent(txn,
          ticket: ticketId,
          event: trailing == null ? 'break_even_stop' : 'trail_armed',
          reason: DeskPaperReason.admitted,
          now: now,
          revision: state.revision);
      _deskScope(current);
      return stop;
    });
  }
}
