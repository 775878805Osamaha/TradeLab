import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('competing watchlist owners cannot erase a newer save', () async {
    final first = WatchlistController(), second = WatchlistController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await Future.wait([first.load(), second.load()]);
    first.toggleFavorite('BTCUSDT');
    second.toggleFavorite('ETHUSDT');
    await Future.wait([first.pendingWrites, second.pendingWrites]);
    expect(first.restoreBlocked, isFalse);
    expect(second.restoreBlocked, isTrue);
    await second.load();
    expect(second.favorites, contains('BTCUSDT'));
    expect(second.favorites, isNot(contains('ETHUSDT')));
    second.toggleFavorite('ETHUSDT');
    await second.pendingWrites;
    await first.load();
    expect(first.favorites, containsAll(['BTCUSDT','ETHUSDT']));
  });

  test('malformed or future fields cannot be silently normalized on write', () async {
    const key = WatchlistController.storageKey;
    for (final raw in [
      '{"version":1,"favorites":["BTCUSDT",4]}',
      '{"version":1,"favorites":[],"futureMode":true}',
      '{"version":1,"favorites":[],"collections":[{"id":1,"name":"A","symbols":[null]}]}',
    ]) {
      FlutterSecureStorage.setMockInitialValues({key:raw});
      final watch = WatchlistController();
      await watch.load();
      watch.toggleFavorite('ETHUSDT');
      await watch.pendingWrites;
      expect(watch.restoreBlocked,isTrue);
      expect(await const FlutterSecureStorage().read(key:key),raw);
      watch.dispose();
    }
  });

  test('explicit public membership is source-bound and never switches lists', () async {
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    final eth = tradeSymbols.singleWhere((item) => item.code == 'ETHUSDT');
    const lookalike = TradeSymbol('ETHUSDT', 'wrong source',
      InstrumentKind.crypto, TradeSource.ctrader);
    final first = watch.createCollection('Focus')!;
    final other = watch.createCollection('Other')!;
    expect(watch.selectCollection(first), isTrue);
    var notifications = 0;
    watch.addListener(() => notifications++);
    expect(watch.publicTargets(lookalike), isEmpty);
    expect(watch.setPublicMembership(lookalike, collectionId: other, saved: true), isFalse);
    expect(watch.setPublicMembership(eth, collectionId: other, saved: true), isTrue);
    expect(watch.setPublicMembership(eth, collectionId: other, saved: true), isTrue);
    expect(notifications, 1);
    expect(watch.activeCollectionId, first);
    expect(watch.favorites, isEmpty);
    expect(watch.publicTargets(eth).singleWhere((row) => row.id == other).saved, isTrue);
    expect(watch.removeCollection(other), isTrue);
    expect(watch.setPublicMembership(eth, collectionId: other, saved: false), isFalse);
    expect(watch.setPublicMembership(eth, collectionId: other + 99, saved: true), isFalse);
    expect(watch.setPublicMembership(eth, collectionId: null, saved: true), isTrue);
    await watch.pendingWrites;
    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.activeCollectionId, first);
    expect(restored.favorites, isEmpty);
    expect(restored.publicTargets(eth).singleWhere((row) => row.id == null).saved, isTrue);
  });

  test('moves an exact public symbol atomically and rejects stale or foreign moves', () async {
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    final eth = tradeSymbols.singleWhere((item) => item.code == 'ETHUSDT');
    const lookalike = TradeSymbol('ETHUSDT', 'wrong source',
        InstrumentKind.crypto, TradeSource.ctrader);
    final origin = watch.createCollection('Source list')!;
    watch.toggleFavorite(eth.code);
    watch.toggleFavorite('BTCUSDT');
    final dest = watch.createCollection('Destination list')!;
    watch.toggleFavorite('XAUUSD');
    final duplicate = watch.createCollection('Other list')!;
    watch.toggleFavorite(eth.code);
    expect(watch.selectCollection(origin), isTrue);
    expect(watch.draftPublicMove(lookalike), isNull);
    final lease = watch.draftPublicMove(eth)!;
    expect(lease.targets.map((row) => row.id), [null, dest]);
    expect(watch.commitPublicMove(lease, duplicate), isFalse);
    expect(watch.renameCollection(dest, 'Renamed destination'), isTrue);
    expect(watch.commitPublicMove(lease, dest), isFalse);
    expect(watch.favorites, {'BTCUSDT', 'ETHUSDT'});
    final fresh = watch.draftPublicMove(eth)!;
    var changes = 0;
    watch.addListener(() => changes++);
    expect(watch.commitPublicMove(fresh, dest), isTrue);
    expect(changes, 1);
    expect(watch.activeCollectionId, origin);
    expect(watch.favorites, {'BTCUSDT'});
    expect(watch.collections.singleWhere((row) => row.id == dest).symbols,
        {'XAUUSD', 'ETHUSDT'});
    expect(watch.collections.singleWhere((row) => row.id == duplicate).symbols, {'ETHUSDT'});
    expect(watch.commitPublicMove(fresh, dest), isFalse);
    expect(changes, 1);
    await watch.pendingWrites;
    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.activeCollectionId, origin);
    expect(restored.favorites, {'BTCUSDT'});
    expect(restored.collections.singleWhere((row) => row.id == dest).symbols,
        {'XAUUSD', 'ETHUSDT'});
    expect(restored.commitPublicMove(fresh, null), isFalse);
  });

  test('named order is a checked permutation isolated to the active collection', () async {
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    final active = watch.createCollection('Priority')!;
    watch.toggleFavorite('ETHUSDT');
    watch.toggleFavorite('BTCUSDT');
    final other = watch.createCollection('Other')!;
    watch.toggleFavorite('XAUUSD');
    expect(watch.selectCollection(active), isTrue);
    List<String> shown(WatchlistController subject) =>
        subject.visible(favoritesOnly: true).map((s) => s.code).toList();
    final draft = watch.draftNamedOrder(active)!;
    expect(draft.symbols, ['BTCUSDT', 'ETHUSDT']);
    expect(watch.draftNamedOrder(other), isNull);
    expect(watch.saveNamedOrder(draft, ['ETHUSDT', 'ETHUSDT']), isFalse);
    expect(watch.saveNamedOrder(draft, ['ETHUSDT', 'XAUUSD']), isFalse);
    expect(watch.saveNamedOrder(draft, ['ETHUSDT', 'BTCUSDT']), isTrue);
    expect(shown(watch), ['ETHUSDT', 'BTCUSDT']);
    expect(watch.saveNamedOrder(draft, ['BTCUSDT', 'ETHUSDT']), isFalse);
    expect(watch.visible().where((s) => s.source == TradeSource.binance)
        .map((s) => s.code), ['BTCUSDT', 'ETHUSDT']);
    watch.setSort(WatchlistSort.alphabetical);
    expect(shown(watch), ['BTCUSDT', 'ETHUSDT']);
    watch.setSort(WatchlistSort.sourceOrder);
    expect(watch.selectCollection(other), isTrue);
    expect(shown(watch), ['XAUUSD']);
    expect(watch.selectCollection(active), isTrue);

    final raced = watch.draftNamedOrder(active)!;
    watch.toggleFavorite('USDJPY');
    watch.toggleFavorite('USDJPY');
    expect(watch.saveNamedOrder(raced, ['BTCUSDT', 'ETHUSDT']), isFalse);
    await watch.pendingWrites;
    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.activeCollectionId, active);
    expect(shown(restored), ['ETHUSDT', 'BTCUSDT']);
    expect(restored.saveNamedOrder(watch.draftNamedOrder(active)!,
      ['BTCUSDT', 'ETHUSDT']), isFalse);
  });

  test('shared favorites and ordering persist across new controllers',
      () async {
    final first = WatchlistController();
    await first.load();
    expect(first.favorites, {'XAUUSD', 'EURUSD'});
    first.toggleFavorite('XAUUSD');
    first.toggleFavorite('BTCUSDT');
    first.setSort(WatchlistSort.favoritesFirst);
    await first.pendingWrites;
    first.dispose();
    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.favorites, {'EURUSD', 'BTCUSDT'});
    expect(restored.sort, WatchlistSort.favoritesFirst);
    expect(
        restored.visible().take(2).map((s) => s.code), ['EURUSD', 'BTCUSDT']);
    expect(
        restored
            .visible(category: InstrumentKind.crypto, favoritesOnly: true)
            .map((s) => s.code),
        ['BTCUSDT']);
    expect(restored.visible(query: '  btc ').map((s) => s.code), ['BTCUSDT']);
    expect(restored.visible(query: 'بيتكوين').map((s) => s.code), ['BTCUSDT']);
  });

  test(
      'unknown symbols never enter favorites and an empty list survives restart',
      () async {
    final first = WatchlistController();
    first.toggleFavorite('INVALID');
    first.toggleFavorite('XAUUSD');
    first.toggleFavorite('EURUSD');
    await first.pendingWrites;
    first.dispose();
    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.favorites, isEmpty);
    expect(restored.visible(favoritesOnly: true), isEmpty);
  });

  test('corrupt saved preferences preserve safe defaults', () async {
    FlutterSecureStorage.setMockInitialValues({
      WatchlistController.storageKey: '{bad json',
    });
    final controller = WatchlistController();
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.favorites, {'XAUUSD', 'EURUSD'});
    expect(controller.sort, WatchlistSort.sourceOrder);
  });

  test(
      'named watchlists isolate membership, restore selection and retain the original',
      () async {
    final first = WatchlistController();
    final alpha = first.createCollection('  جلسة   نيويورك  ')!;
    expect(first.activeCollectionName, 'جلسة نيويورك');
    expect(first.favorites, isEmpty);
    first.toggleFavorite('BTCUSDT');
    final beta = first.createCollection('Long term')!;
    first.toggleFavorite('ETHUSDT');
    expect(first.createCollection('long  term'), isNull);
    expect(first.renameCollection(beta, 'جلسة نيويورك'), isFalse);
    expect(first.renameCollection(beta, 'Long view'), isTrue);
    expect(first.selectCollection(alpha), isTrue);
    expect(first.visible(favoritesOnly: true).map((s) => s.code), ['BTCUSDT']);
    await first.pendingWrites;
    first.dispose();

    final restored = WatchlistController();
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.activeCollectionId, alpha);
    expect(restored.favorites, {'BTCUSDT'});
    expect(restored.collections.where((item) => item.id == beta).single.symbols,
        {'ETHUSDT'});
    expect(restored.removeCollection(alpha), isTrue);
    expect(restored.activeCollectionId, isNull);
    expect(restored.favorites, {'XAUUSD', 'EURUSD'});
    expect(restored.selectCollection(beta), isTrue);
    expect(restored.favorites, {'ETHUSDT'});
    expect(restored.createCollection('Fresh'), greaterThan(beta));
    await restored.pendingWrites;
  });

  test(
      'collection inventory is bounded and malformed input cannot replace v1 favorites',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      WatchlistController.storageKey:
          '{"version":1,"favorites":["BTCUSDT"],"collections":[{"id":1,"name":"bad","symbols":"BTCUSDT"}],"activeCollection":1}',
    });
    final watch = WatchlistController();
    addTearDown(watch.dispose);
    await watch.load();
    expect(watch.collections, isEmpty);
    expect(watch.favorites, {'BTCUSDT'});
    expect(watch.createCollection('a\u202Eb'), isNull);
    expect(watch.createCollection(' '), isNull);
    for (var index = 0; index < WatchlistController.maxCollections; index++) {
      expect(watch.createCollection('List $index'), isNotNull);
    }
    expect(watch.createCollection('Over limit'), isNull);
    expect(watch.selectCollection(9999), isFalse);
    await watch.pendingWrites;
  });
}
