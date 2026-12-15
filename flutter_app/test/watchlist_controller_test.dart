import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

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
