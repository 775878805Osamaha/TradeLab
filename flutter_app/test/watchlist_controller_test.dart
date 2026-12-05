import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('shared favorites and ordering persist across new controllers', () async {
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
    expect(restored.visible().take(2).map((s) => s.code), ['EURUSD', 'BTCUSDT']);
    expect(restored.visible(category: InstrumentKind.crypto,
      favoritesOnly: true).map((s) => s.code), ['BTCUSDT']);
    expect(restored.visible(query: '  btc ').map((s) => s.code), ['BTCUSDT']);
    expect(restored.visible(query: 'بيتكوين').map((s) => s.code), ['BTCUSDT']);
  });

  test('unknown symbols never enter favorites and an empty list survives restart', () async {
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
}
