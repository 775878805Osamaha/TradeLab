import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_candle_store.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final gold = tradeSymbols.firstWhere((s) => s.code == 'XAUUSD');
  final btc = tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT');

  test('broker account identity cannot be omitted or mixed', () {
    expect(() => MarketCandleStore.key(gold, '1m', null), throwsArgumentError);
    expect(MarketCandleStore.key(gold, '1m', 'one'),
        isNot(MarketCandleStore.key(gold, '1m', 'two')));
    expect(MarketCandleStore.key(btc, '1m', null), contains('binance'));
    // Old cache keys are retained on disk but must not be displayed under
    // the stricter continuity policy, for intraday as well as calendar bars.
    for (final frame in const ['1m','1h','1D','1W','1M']) {
      expect(MarketCandleStore.key(gold, frame, 'one'),
          endsWith(':broker-continuity-v3'));
    }
    expect(MarketCandleStore.key(btc, '1D', null),
        endsWith(':exchange-continuity-v1'));
  });

  test('persist 120 verified market candles; no fabricated gaps', () async {
    final account = 'cache-test-${DateTime.now().microsecondsSinceEpoch}';
    final bars = List<MarketBar>.generate(120, (i) {
      final price = 4000.0 + i * .5;
      return MarketBar(1700000000000 + i * 60000,
          TradeCandle(price, price + .6, price - .2, price + .1));
    });
    await MarketCandleStore.archive(gold, '1m', account, bars,
        markFresh: true);
    expect(await MarketCandleStore.isFresh(gold, '1m', account), isTrue);
    final loaded = await MarketCandleStore.read(gold, '1m', account);
    expect(loaded.length, 120);
    expect(loaded.first.timestamp, bars.first.timestamp);
    expect(loaded.last.candle.close, bars.last.candle.close);
    expect(await MarketCandleStore.read(gold, '1m', 'another-account'), isEmpty);

    // A second broker page leaves a missing minute missing, rather than
    // painting a plausible but invented OHLC gap filler.
    final appended = MarketBar(bars.last.timestamp + 120000,
        const TradeCandle(4059, 4060, 4058, 4059.5));
    await MarketCandleStore.archive(gold, '1m', account, [appended]);
    final after = await MarketCandleStore.read(gold, '1m', account);
    expect(after.length, 121);
    expect(after.last.timestamp - after[119].timestamp, 120000);
  });

  test('reject invalid OHLC before disk write', () async {
    final invalid = [const MarketBar(1234, TradeCandle(5, 4, 6, 4))];
    await expectLater(
      MarketCandleStore.archive(gold, '1m', 'bad-test', invalid),
      throwsA(isA<MarketDataException>()),
    );
  });

  test('identical broker overlap preserves verified history and gaps', () {
    const earlier = [
      MarketBar(1000, TradeCandle(10, 12, 9, 11)),
      MarketBar(3000, TradeCandle(11, 13, 10, 12)),
    ];
    const newer = [
      MarketBar(3000, TradeCandle(11, 13, 10, 12)),
      MarketBar(4000, TradeCandle(13, 15, 12, 14)),
    ];
    final merged = MarketCandleStore.mergeVerified(earlier, newer);
    expect(merged.map((bar) => bar.timestamp), [1000, 3000, 4000]);
    expect(merged[1].candle.close, 12);
    expect(() => merged.add(newer.last), throwsUnsupportedError);
  });

  test('disconnected pages fetch missing broker history before merging', () async {
    MarketBar bar(int ts)=>MarketBar(ts,const TradeCandle(10,12,9,11));
    final older=[bar(1000),bar(2000)],latest=[bar(6000),bar(7000)];
    final cursors=<int>[];
    final result=await MarketCandleStore.bridgeVerified(older,latest,
      olderPage:(before)async{
        cursors.add(before);
        return before==5999?[bar(4000),bar(5000)]:[bar(2000),bar(3000)];
      });
    expect(cursors,[5999,3999]);
    expect(result.map((b)=>b.timestamp),[1000,2000,3000,4000,5000,6000,7000]);
    // A broker-confirmed session gap is not filled with invented prices.
    final sessionGap=await MarketCandleStore.bridgeVerified(older,
      [bar(2000),bar(9000)],olderPage:(_)async=>throw StateError('No extra page needed'));
    expect(sessionGap.map((b)=>b.timestamp),[1000,2000,9000]);
    for(final response in [<MarketBar>[],[bar(1000),bar(3000)],[bar(6000)]]){
      await expectLater(MarketCandleStore.bridgeVerified(older,latest,
        olderPage:(_)async=>response,maxPages:1),throwsA(isA<MarketDataException>()));
    }
    await expectLater(MarketCandleStore.bridgeVerified(older,latest,
      olderPage:(_)async=>[bar(2000)],maxPages:0),throwsA(isA<MarketDataException>()));
    await expectLater(MarketCandleStore.bridgeVerified(older,latest,
      olderPage:(_)async=>[const MarketBar(2000,TradeCandle(10,15,9,11))]),
      throwsA(isA<MarketDataException>()));
  });

  test('verified empty session windows are searched without inventing bars', () async {
    MarketBar bar(int t)=>MarketBar(t,const TradeCandle(10,12,9,11));
    final old=[bar(1000),bar(2000)],latest=[bar(8000),bar(9000)];
    final cursors=<int>[];
    final merged=await MarketCandleStore.bridgeVerified(old,latest,
      verifiedEmptyWindowMs:2000,olderPage:(before)async{
        cursors.add(before);
        if(before==7999)return [];
        if(before==5998)return [bar(4000),bar(5000)];
        return [bar(2000),bar(3000)];
      });
    expect(cursors,[7999,5998,3999]);
    expect(merged.map((b)=>b.timestamp),[1000,2000,3000,4000,5000,8000,9000]);
    await expectLater(MarketCandleStore.bridgeVerified(old,latest,
      verifiedEmptyWindowMs:2000,maxPages:2,olderPage:(_)async=>[]),
      throwsA(isA<MarketDataException>()));
  });

  test('reject broker revisions of an archived closed candle', () {
    const earlier = [
      MarketBar(1000, TradeCandle(10, 12, 9, 11)),
      MarketBar(3000, TradeCandle(11, 13, 10, 12)),
    ];
    const conflicting = [
      MarketBar(3000, TradeCandle(12, 14, 11, 13)),
      MarketBar(4000, TradeCandle(13, 15, 12, 14)),
    ];
    expect(
      () => MarketCandleStore.mergeVerified(earlier, conflicting),
      throwsA(isA<MarketDataException>()),
    );
    // A rejected refresh never mutates the previously authenticated history.
    expect(earlier.last.candle.close, 12);
  });

  test('verified merge has a positive cap and retains newest timestamps', () {
    const old = [MarketBar(1000, TradeCandle(10, 11, 9, 10))];
    const recent = [
      MarketBar(2000, TradeCandle(11, 12, 10, 11)),
      MarketBar(3000, TradeCandle(12, 13, 11, 12)),
    ];
    expect(() => MarketCandleStore.mergeVerified(old, recent, maxCount: 0),
        throwsArgumentError);
    final limited = MarketCandleStore.mergeVerified(old, recent, maxCount: 2);
    expect(limited.map((bar) => bar.timestamp), [2000, 3000]);
  });
  test('bounded merge still verifies conflicts in the discarded prefix', () {
    const early = MarketBar(1000, TradeCandle(10, 12, 9, 11));
    const oldRevision = MarketBar(1000, TradeCandle(10, 13, 9, 11));
    const middle = MarketBar(2000, TradeCandle(11, 13, 10, 12));
    const latest = MarketBar(3000, TradeCandle(12, 14, 11, 13));
    expect(MarketCandleStore.mergeVerified([early, middle], [early, latest],
        maxCount: 1), [latest]);
    expect(() => MarketCandleStore.mergeVerified(
        [early, middle], [oldRevision, latest], maxCount: 1),
        throwsA(isA<MarketDataException>()));
  });

  test('SQLite preserves known tick count and fills only unknown metadata', () async {
    final account = 'volume-${DateTime.now().microsecondsSinceEpoch}';
    const t = 1700000200000;
    const bare = MarketBar(t, TradeCandle(10,12,9,11));
    const known = MarketBar(t, TradeCandle(10,12,9,11,sourceVolume:733));
    const later = MarketBar(t, TradeCandle(10,12,9,11,sourceVolume:999));
    await MarketCandleStore.archive(gold,'3m',account,[bare]);
    expect((await MarketCandleStore.read(gold,'3m',account)).single.candle.sourceVolume,isNull);
    await MarketCandleStore.archive(gold,'3m',account,[known]);
    await MarketCandleStore.archive(gold,'3m',account,[later]);
    await MarketCandleStore.archive(gold,'3m',account,[bare]);
    expect((await MarketCandleStore.read(gold,'3m',account)).single.candle.sourceVolume,733);
    expect(MarketCandleStore.mergeVerified([known],[later]).single.candle.sourceVolume,733);
  });
  test('SQLite archive is idempotent and never overwrites broker OHLC', () async {
    final account = 'integrity-${DateTime.now().microsecondsSinceEpoch}';
    const start = 1700000000000;
    const initial = [
      MarketBar(start, TradeCandle(10, 12, 9, 11)),
      MarketBar(start + 180000, TradeCandle(13, 15, 12, 14)),
    ];
    await MarketCandleStore.archive(gold, '1m', account, initial);
    await MarketCandleStore.archive(gold, '1m', account, initial);

    const newAndConflicting = [
      MarketBar(start + 60000, TradeCandle(11, 13, 10, 12)),
      MarketBar(start + 180000, TradeCandle(13, 16, 12, 15)),
    ];
    await expectLater(
      MarketCandleStore.archive(gold, '1m', account, newAndConflicting),
      throwsA(isA<MarketDataException>()),
    );

    final after = await MarketCandleStore.read(gold, '1m', account);
    expect(after.length, 2);
    expect(after.map((bar) => bar.timestamp), [
      start, start + 180000,
    ]);
    expect(after.last.candle.high, 15);
    expect(after.last.candle.close, 14);
  });

  test('archived overlap is not resubmitted as an insert', () async {
    final account = 'skip-insert-${DateTime.now().microsecondsSinceEpoch}';
    const unknown = MarketBar(1700000220000, TradeCandle(10, 12, 9, 11));
    const known = MarketBar(1700000220000,
        TradeCandle(10, 12, 9, 11, sourceVolume: 0));
    await MarketCandleStore.archive(gold, '3m', account, [unknown]);

    final factory = databaseFactoryFfi;
    final path = '${await factory.getDatabasesPath()}/tradelab_market_candles.db';
    final db = await factory.openDatabase(path);
    final key = MarketCandleStore.key(gold, '3m', account);
    const trigger = 'forbid_duplicate_fixture_insert';
    await db.execute('''
      CREATE TRIGGER $trigger BEFORE INSERT ON candle_history
      WHEN NEW.cache_key = '$key'
       AND EXISTS (SELECT 1 FROM candle_history
                   WHERE cache_key = NEW.cache_key AND timestamp_ms = NEW.timestamp_ms)
      BEGIN SELECT RAISE(ABORT, 'redundant insert reached SQLite'); END
    ''');
    try {
      await MarketCandleStore.archive(gold, '3m', account, [known]);
      await MarketCandleStore.archive(gold, '3m', account, [known]);
      final restored = await MarketCandleStore.read(gold, '3m', account);
      expect(restored.single.candle.sourceVolume, 0);
    } finally {
      await db.execute('DROP TRIGGER IF EXISTS $trigger');
    }
  });

  test('archive only the bars submitted before the first await', () async {
    final account = 'owned-window-${DateTime.now().microsecondsSinceEpoch}';
    const at = 1700000220000;
    final providerWindow = [
      const MarketBar(at, TradeCandle(10, 12, 9, 11)),
    ];
    final writing = MarketCandleStore.archive(gold, '3m', account,
        providerWindow, markFresh: true);
    providerWindow
      ..clear()
      ..add(const MarketBar(at + 180000, TradeCandle(10, 8, 9, 11)));
    await writing;
    final stored = await MarketCandleStore.read(gold, '3m', account);
    expect(stored.single.timestamp, at);
    expect(stored.single.candle.close, 11);
    expect(await MarketCandleStore.isFresh(gold, '3m', account), isTrue);
  });

  test('archive does not publish invalid known volume', () async {
    final account = 'bad-volume-${DateTime.now().microsecondsSinceEpoch}';
    const at = 1700000220000;
    for (final volume in [-1.0, double.infinity, double.nan]) {
      await expectLater(MarketCandleStore.archive(gold, '3m', account, [
        MarketBar(at, TradeCandle(10, 12, 9, 11, sourceVolume: volume)),
      ], markFresh: true), throwsA(isA<MarketDataException>()));
    }
    expect(await MarketCandleStore.read(gold, '3m', account), isEmpty);
    expect(await MarketCandleStore.isFresh(gold, '3m', account), isFalse);
  });
}
