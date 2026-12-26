import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/market_api.dart';
import 'preview34_closed_candles.dart' show preview34HistoryPageSize;

/// Private, bounded cache for closed owner chart pages. This database is
/// neither the market archive nor a trusted source for Replay/backtesting.
final class PreviewOwnerChartCache {
  PreviewOwnerChartCache({DatabaseFactory? factory, String? path})
      : _factory = factory,
        _path = path;

  static final shared = PreviewOwnerChartCache();
  static const _table = 'owner_chart_closed_bar';
  static const _rowLimit = 8192;
  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _db;

  Future<Database> _open() async {
    final factory = _factory ?? databaseFactory;
    final path = _path ??
        p.join(await factory.getDatabasesPath(), 'tradelab_owner_chart_v1.db');
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
                CREATE TABLE $_table (
                  account TEXT NOT NULL, symbol INTEGER NOT NULL,
                  code TEXT NOT NULL, width INTEGER NOT NULL,
                  opened INTEGER NOT NULL, o REAL NOT NULL, h REAL NOT NULL,
                  l REAL NOT NULL, c REAL NOT NULL, volume REAL NOT NULL,
                  PRIMARY KEY (account, symbol, code, width, opened)
                )
              ''');
          await db.execute(
            'CREATE INDEX owner_chart_retention ON $_table(opened)',
          );
        },
      ),
    );
  }

  /// Reconcile only the freshly admitted page; cache hits do not authenticate
  /// a session and never extend, fill or certify a gap in the requested page.
  Future<void> remember({
    required String account,
    required int symbol,
    required String code,
    required int width,
    required List<MarketBar> page,
    required bool Function() isCurrent,
  }) async {
    void requireCurrent() {
      if (!isCurrent()) {
        throw const FormatException('Retired owner chart session');
      }
    }

    requireCurrent();
    if (!RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(account) ||
        symbol <= 0 ||
        code.isEmpty ||
        code.length > 140 ||
        width <= 0 ||
        page.isEmpty ||
        page.length > preview34HistoryPageSize) {
      throw const FormatException('Invalid owner chart page identity');
    }
    validateBars(page);
    for (final bar in page) {
      final volume = bar.candle.sourceVolume;
      if (bar.timestamp < width ||
          bar.timestamp % width != 0 ||
          volume == null ||
          !volume.isFinite ||
          volume < 0) {
        throw const FormatException('Invalid closed owner chart bar');
      }
    }
    final pending = _db ??= _open();
    final Database db;
    try {
      db = await pending;
    } catch (_) {
      if (identical(_db, pending)) _db = null;
      rethrow;
    }
    requireCurrent();
    const namespace = 'account = ? AND symbol = ? AND code = ? AND width = ?';
    final scope = [account, symbol, code, width];
    await db.transaction((txn) async {
      requireCurrent();
      final byOpen = {for (final bar in page) bar.timestamp: bar.candle};
      final placeholders = List.filled(page.length, '?').join(',');
      final existing = await txn.query(
        _table,
        where: '$namespace AND opened IN ($placeholders)',
        whereArgs: [...scope, ...byOpen.keys],
      );
      requireCurrent();
      for (final row in existing) {
        final bar = byOpen.remove(row['opened'])!;
        if (row['o'] != bar.open ||
            row['h'] != bar.high ||
            row['l'] != bar.low ||
            row['c'] != bar.close ||
            row['volume'] != bar.sourceVolume) {
          throw const FormatException('Conflicting closed owner chart bar');
        }
      }
      final write = txn.batch();
      for (final entry in byOpen.entries) {
        final bar = entry.value;
        write.insert(_table, {
          'account': account,
          'symbol': symbol,
          'code': code,
          'width': width,
          'opened': entry.key,
          'o': bar.open,
          'h': bar.high,
          'l': bar.low,
          'c': bar.close,
          'volume': bar.sourceVolume,
        });
      }
      // Total rows are bounded across all account/symbol/timeframe namespaces.
      // Retention may evict older rows, but never copies one into another scope.
      if (byOpen.isNotEmpty) {
        write.rawDelete(
          'DELETE FROM $_table WHERE rowid IN ('
          'SELECT rowid FROM $_table ORDER BY opened DESC, rowid DESC '
          'LIMIT -1 OFFSET ?)',
          [_rowLimit],
        );
        await write.commit(noResult: true);
      }
      // A generation retired while SQL was in flight rolls back.
      requireCurrent();
    });
    requireCurrent();
  }
}
