import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'market_api.dart';
import 'tradelab_data.dart';

/// Locally archived, source-validated time candles. A broker account is part
/// of the identity: history from one account is never shown as another's.
/// No candle is synthesized between two verified timestamps.
class MarketCandleStore {
  MarketCandleStore._();

  static Database? _database;
  static Future<Database>? _opening;

  static String key(TradeSymbol symbol, String timeframe, String? accountId) {
    if (symbol.source == TradeSource.ctrader &&
        (accountId == null || accountId.isEmpty)) {
      throw ArgumentError('A cTrader account is required for cached candles');
    }
    // Preserve legacy rows on disk. Old windows could contain disconnected
    // pages or miss the last candle at a Binance page boundary.
    final closedPolicy = symbol.source == TradeSource.ctrader
        ? ':broker-continuity-v3' : ':exchange-continuity-v1';
    return '${symbol.source.name}:${accountId ?? 'public'}:${symbol.code}:$timeframe$closedPolicy';
  }

  /// Merge verified provider windows by timestamp without inventing gaps.
  /// An already archived *closed* candle must not change silently on refresh:
  /// conflicting broker OHLC indicates a source revision or corrupt archive.
  /// Replay must never inherit those revisions as if its past were unchanged.
  static List<MarketBar> mergeVerified(
      List<MarketBar> existing, List<MarketBar> fetched,
      {int maxCount = 100000}) {
    if (maxCount <= 0) {
      throw ArgumentError.value(maxCount, 'maxCount', 'Must be positive');
    }
    validateBars(existing);
    validateBars(fetched);
    // Both inputs are strictly increasing. Walk them backwards so the
    // temporary result never exceeds the retained count. Still validate old
    // overlaps after the result is full, including the discarded prefix.
    final newestFirst = <MarketBar>[];
    var left = existing.length - 1;
    var right = fetched.length - 1;
    while (left >= 0 || right >= 0) {
      final archived = left >= 0 ? existing[left] : null;
      final fresh = right >= 0 ? fetched[right] : null;
      final MarketBar chosen;
      if (fresh == null || (archived != null && archived.timestamp > fresh.timestamp)) {
        chosen = archived!;
        left--;
      } else if (archived == null || fresh.timestamp > archived.timestamp) {
        chosen = fresh;
        right--;
      } else {
        if (archived.candle.open != fresh.candle.open ||
            archived.candle.high != fresh.candle.high ||
            archived.candle.low != fresh.candle.low ||
            archived.candle.close != fresh.candle.close) {
          throw const MarketDataException(
            'تعارض بين الشموع المحفوظة وبيانات المصدر. '
            'أوقفنا تحديث الشارت لحماية Replay؛ تحقق من مصدر البيانات.');
        }
        // Fill previously unknown volume, but never replace known metadata.
        chosen = archived.candle.sourceVolume == null ? fresh : archived;
        left--;
        right--;
      }
      if (newestFirst.length < maxCount) newestFirst.add(chosen);
    }
    return List<MarketBar>.unmodifiable(newestFirst.reversed);
  }

  /// Repair a disconnected cached/latest boundary using real broker pages.
  /// A shared last archived timestamp is mandatory before combining windows.
  /// A genuine weekend/session gap within a verified page remains untouched.
  static Future<List<MarketBar>> bridgeVerified(
      List<MarketBar> existing, List<MarketBar> fetched, {
      required Future<List<MarketBar>> Function(int beforeMs) olderPage,
      int maxPages = 8, int verifiedEmptyWindowMs = 0}) async {
    validateBars(existing);
    validateBars(fetched);
    if (existing.isEmpty || fetched.isEmpty) return mergeVerified(existing,fetched);
    final boundary=existing.last.timestamp;
    if(fetched.last.timestamp<boundary){
      throw const MarketDataException('أعاد مصدر السوق تاريخًا أقدم من آخر شمعة محفوظة.');
    }
    var verified=List<MarketBar>.of(fetched);
    var pages=0;
    var before=verified.first.timestamp-1;
    while(verified.first.timestamp>boundary && pages<maxPages && before>=boundary){
      final older=await olderPage(before);
      pages++;
      validateBars(older);
      if(older.isEmpty){
        // Only the caller's exact, successfully verified empty request
        // window may advance the cursor. No synthetic bars are inserted.
        if(verifiedEmptyWindowMs<=0)break;
        before-=verifiedEmptyWindowMs+1;
        continue;
      }
      if(older.last.timestamp>before)break;
      verified=[...older,...verified];
      before=older.first.timestamp-1;
    }
    if(!verified.any((bar)=>bar.timestamp==boundary)){
      throw const MarketDataException(
        'توجد فترة غير محمّلة بين الشموع المحفوظة والجديدة. لم ندمج الصفحات المنفصلة.');
    }
    return mergeVerified(existing,verified);
  }

  static Future<Database> _open() async {
    if (_database != null) return _database!;
    final pending = _opening ??= _openDatabase();
    try {
      return _database = await pending;
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  static Future<Database> _openDatabase() async {
    final root = await getDatabasesPath();
    return openDatabase(path.join(root, 'tradelab_market_candles.db'),
      version: 2,
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE candle_history ADD COLUMN source_volume REAL');
        }
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE candle_history (
            cache_key TEXT NOT NULL,
            timestamp_ms INTEGER NOT NULL,
            open REAL NOT NULL,
            high REAL NOT NULL,
            low REAL NOT NULL,
            close REAL NOT NULL,
            source_volume REAL,
            PRIMARY KEY (cache_key, timestamp_ms)
          )
        ''');
        await db.execute('''
          CREATE TABLE candle_sync (
            cache_key TEXT PRIMARY KEY,
            verified_at_ms INTEGER NOT NULL
          )
        ''');
      },
    );
  }

  /// Returns only stored provider bars in ascending time order; the caller
  /// must additionally verify that the correct source is authenticated.
  static Future<List<MarketBar>> read(
      TradeSymbol symbol, String timeframe, String? accountId,
      {int limit = 100000}) async {
    final db = await _open();
    final rows = await db.query('candle_history',
        where: 'cache_key = ?', whereArgs: [key(symbol, timeframe, accountId)],
        orderBy: 'timestamp_ms DESC', limit: limit);
    final bars = rows.reversed.map((row) => MarketBar(
      row['timestamp_ms'] as int,
      TradeCandle(
        (row['open'] as num).toDouble(),
        (row['high'] as num).toDouble(),
        (row['low'] as num).toDouble(),
        (row['close'] as num).toDouble(),
        sourceVolume: (row['source_volume'] as num?)?.toDouble(),
      ),
    )).toList(growable: false);
    validateBars(bars);
    return bars;
  }

  static Future<bool> isFresh(
      TradeSymbol symbol, String timeframe, String? accountId,
      {Duration maxAge = const Duration(seconds: 90)}) async {
    final db = await _open();
    final rows = await db.query('candle_sync', columns: ['verified_at_ms'],
        where: 'cache_key = ?',
        whereArgs: [key(symbol, timeframe, accountId)], limit: 1);
    if (rows.isEmpty) return false;
    final age = DateTime.now().toUtc().millisecondsSinceEpoch -
        (rows.first['verified_at_ms'] as int);
    return age >= 0 && age <= maxAge.inMilliseconds;
  }

  /// Only call this after the source API has validated OHLC and timestamps.
  /// Older pagination writes do not refresh the latest-price freshness marker.
  static Future<void> archive(TradeSymbol symbol, String timeframe,
      String? accountId, List<MarketBar> bars,
      {bool markFresh = false}) async {
    if (bars.isEmpty) return;
    // Own the exact window we validate. The caller may reuse its list while
    // SQLite opens or between awaited batches; MarketBar itself is immutable.
    final snapshot = List<MarketBar>.of(bars, growable: false);
    validateBars(snapshot);
    final cacheKey = key(symbol, timeframe, accountId);
    final db = await _open();
    await db.transaction((txn) async {
      // Batched writes support long broker history without one transaction per
      // candle and without storing an enormous JSON blob in memory.
      for (var offset = 0; offset < snapshot.length; offset += 500) {
        final page = snapshot.skip(offset).take(500).toList(growable: false);
        // Query existing rows in one bounded batch (501 bind parameters).
        // Even an older pagination request must not overwrite broker-closed
        // history behind Replay's back. SQLite serializes this transaction.
        final timestamps = page.map((bar) => bar.timestamp).toList(growable: false);
        final archived = await txn.query('candle_history',
          columns: ['timestamp_ms', 'open', 'high', 'low', 'close', 'source_volume'],
          where: 'cache_key = ? AND timestamp_ms IN (${List.filled(page.length, '?').join(',')})',
          whereArgs: [cacheKey, ...timestamps],
        );
        final incoming = <int, MarketBar>{
          for (final bar in page) bar.timestamp: bar,
        };
        final knownVolumeByTime = <int, bool>{};
        for (final row in archived) {
          final timestamp = row['timestamp_ms'] as int;
          knownVolumeByTime[timestamp] = row['source_volume'] != null;
          final candle = incoming[timestamp]!.candle;
          if ((row['open'] as num).toDouble() != candle.open ||
              (row['high'] as num).toDouble() != candle.high ||
              (row['low'] as num).toDouble() != candle.low ||
              (row['close'] as num).toDouble() != candle.close) {
            throw const MarketDataException(
              'تعارض في الشموع التاريخية المؤرشفة. '
              'لم نستبدل أسعارًا سابقة؛ تحقق من بيانات المصدر.');
          }
        }
        final batch = txn.batch();
        for (final bar in page) {
          final knownVolume = knownVolumeByTime[bar.timestamp];
          if (knownVolume != null) {
            // The transaction has already verified immutable OHLC. Existing
            // rows require no write unless previously missing volume arrives.
            if (bar.candle.sourceVolume case final volume? when !knownVolume) {
              batch.update('candle_history', {'source_volume': volume},
                where: 'cache_key = ? AND timestamp_ms = ? AND source_volume IS NULL',
                whereArgs: [cacheKey, bar.timestamp]);
            }
            continue;
          }
          batch.insert('candle_history', {
            'cache_key': cacheKey,
            'timestamp_ms': bar.timestamp,
            'open': bar.candle.open,
            'high': bar.candle.high,
            'low': bar.candle.low,
            'close': bar.candle.close,
            'source_volume': bar.candle.sourceVolume,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        if (batch.length > 0) await batch.commit(noResult: true);
      }
      if (markFresh) {
        await txn.insert('candle_sync', {
          'cache_key': cacheKey,
          'verified_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}
