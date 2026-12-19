import 'dart:math';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'paper_ledger.dart';
import 'paper_desk_execution.dart';
import '../data/market_api.dart';
import '../data/market_controller.dart';
import 'paper_journal_controller.dart';
import '../data/tradelab_data.dart';

part 'paper_desk_db.dart';
part 'paper_trade_service_impl.dart';

abstract class PaperJournalStore {
  Future<List<LedgerEntry>> list(String accountKey);
  Future<void> add(LedgerEntry entry);
  Future<void> delete(String accountKey, int id);
  Future<void> closeTrade(String accountKey, int id,
      {required double exitPrice, required int timestampMs});
  Future<void> close();
}

/// App-private SQLite: not the Kotlin app's Room file and not a broker sync.
class SqlitePaperJournalStore implements PaperJournalStore {
  SqlitePaperJournalStore({DatabaseFactory? factory}) : _factory = factory;

  final DatabaseFactory? _factory;
  Future<Database>? _opening;

  Future<Database> get _database async {
    final opening = _opening ??= _open();
    try {
      return await opening;
    } catch (_) {
      // A failed open must not permanently poison subsequent retries.
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    final factory = _factory ?? databaseFactory;
    final directory = await factory.getDatabasesPath();
    return factory.openDatabase(
      path.join(directory, 'tradelab_flutter_paper_v1.db'),
      options: OpenDatabaseOptions(version: 2, singleInstance: false, onUpgrade: (db, old, version) async {
        if (old < 2) await _installDeskSchema(db);
      }, onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE ledger_entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_key TEXT NOT NULL,
            kind TEXT NOT NULL,
            timestamp_ms INTEGER NOT NULL,
            amount REAL,
            symbol TEXT,
            side TEXT,
            quantity REAL,
            entry_price REAL,
            exit_price REAL,
            fee REAL NOT NULL DEFAULT 0,
            opened_at_ms INTEGER
          )
        ''');
        await db.execute('CREATE INDEX ledger_account_time '
            'ON ledger_entries(account_key, timestamp_ms, id)');
        await _installDeskSchema(db);
      }),
    );
  }

  @override
  Future<List<LedgerEntry>> list(String accountKey) async =>
      _readLedger(await _database, accountKey);

  @override
  Future<void> add(LedgerEntry entry) async {
    entry.validate();
    await (await _database).insert('ledger_entries', _ledgerWire(entry));
  }

  @override
  Future<void> delete(String accountKey, int id) async {
    final db = await _database;
    await db.transaction((txn) async {
      if (accountKey == deskPaperAccount && (await txn.query(
          'desk_paper_tickets', columns: ['id'], where: 'position_id = ?',
          whereArgs: [id], limit: 1)).isNotEmpty) {
        throw StateError('A Desk decision retains its original ledger position');
      }
      await txn.delete('ledger_entries',
        where: 'account_key = ? AND id = ?', whereArgs: [accountKey, id]);
    });
  }

  @override
  Future<void> closeTrade(String accountKey, int id,
      {required double exitPrice, required int timestampMs}) async {
    final db = await _database;
    await db.transaction((txn) async {
      final ticket = accountKey == deskPaperAccount
          ? (await txn.query('desk_paper_tickets',
              where: 'position_id = ?', whereArgs: [id], limit: 1)).firstOrNull
          : null;
      double? fee;
      if (ticket != null) {
        final position = (await txn.query('ledger_entries',
          where: 'account_key = ? AND id = ?', whereArgs: [accountKey, id],
          limit: 1)).single;
        fee = (position['fee'] as num).toDouble() +
            (position['quantity'] as num).toDouble() * exitPrice * deskPaperFeeRate;
        if (!fee.isFinite) throw StateError('Invalid simulated fee');
      }
      final affected = await txn.update('ledger_entries', {
        'kind': LedgerKind.closedTrade.name, 'exit_price': exitPrice,
        'timestamp_ms': timestampMs, if (fee != null) 'fee': fee,
      }, where: 'account_key = ? AND id = ? AND kind = ? AND timestamp_ms <= ?',
         whereArgs: [accountKey, id, LedgerKind.openTrade.name, timestampMs]);
      if (affected != 1) throw StateError('الصفقة لم تعد مفتوحة أو تغيّر الحساب.');
      if (ticket != null) {
        final ticketId = ticket['id'] as String;
        await txn.update('desk_paper_tickets', {
          'state': DeskPaperState.closed.name, 'reason': DeskPaperReason.manualClose.name,
          'updated_at': timestampMs, 'exit_price': exitPrice,
        }, where: 'id = ?', whereArgs: [ticketId]);
        await _deskEvent(txn, ticket: ticketId, event: 'exit',
          reason: DeskPaperReason.manualClose, now: timestampMs,
          revision: (await _deskState(txn)).revision);
      }
    });
  }

  @override
  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) {
      try { await (await opening).close(); }
      catch (_) { /* The database may not exist in widget-test hosts. */ }
    }
  }
}
