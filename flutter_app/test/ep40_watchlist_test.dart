import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_markets_browse.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const _key = WatchlistController.storageKey;
const _storage = FlutterSecureStorage();
final _full = List.generate(WatchlistController.maxMembers, (i) => 'S${i}USDT');
final _btc = tradeSymbols.singleWhere((s) => s.code == 'BTCUSDT');
final _eth = tradeSymbols.singleWhere((s) => s.code == 'ETHUSDT');

Future<WatchlistController> _open([Map<String, Object>? initial]) async {
  if (initial != null) {
    FlutterSecureStorage.setMockInitialValues({_key: jsonEncode({'version': 1, ...initial})});
  }
  final watch = WatchlistController();
  addTearDown(watch.dispose);
  await watch.load();
  return watch;
}

void main() {
  tearDown(() => FlutterSecureStorage.setMockInitialValues({}));

  test('retain valid v1 favorites on first open and a complete snapshot on reload', () async {
    final watch = await _open({
      'favorites': ['BTCUSDT'],
      'collections': [{'id': 1, 'name': 'Test', 'symbols': ['BTCUSDT', 'BTCUSDT']}],
    });
    expect(watch.restoreBlocked, isTrue);
    expect(watch.builtInFavorites, {'BTCUSDT'});
    expect(watch.collections, isEmpty);
    final malformed = await _storage.read(key: _key);
    await _storage.write(key: _key, value: jsonEncode({
      'version': 1, 'favorites': ['ETHUSDT'],
      'collections': [{'id': 1, 'name': 'Saved', 'symbols': ['BTCUSDT']}],
    }));
    await watch.load();
    expect(watch.restoreBlocked, isFalse);
    await _storage.write(key: _key, value: malformed);
    await watch.load();
    expect(watch.restoreBlocked, isTrue);
    expect(watch.builtInFavorites, {'ETHUSDT'});
    expect(watch.collections.single.name, 'Saved');
    expect(await _storage.read(key: _key), malformed);
  });

  test('v1 full memberships cannot overflow on toggle, explicit add or move', () async {
    final watch = await _open({
      'favorites': ['BTCUSDT'],
      'collections': [{'id': 1, 'name': 'Full', 'symbols': _full}],
    });
    expect(watch.restoreBlocked, isFalse);
    expect(watch.hasMemberRoom(1), isFalse);
    expect(watch.draftPublicMove(_btc), isNull);
    expect(watch.setPublicMembership(_btc, collectionId: 1, saved: true), isFalse);
    expect(watch.selectCollection(1), isTrue);
    watch.toggleFavorite(_eth.code);
    expect(watch.favorites, hasLength(1200));
    expect(watch.isFavorite(_eth.code), isFalse);
    await watch.pendingWrites;
    final restored = await _open();
    expect(restored.restoreBlocked, isFalse);
    expect(restored.favorites, orderedEquals(_full));
    expect(restored.builtInFavorites, {'BTCUSDT'});
  });

  test('offline reordering preserves unavailable codes without granting market access', () async {
    final watch = await _open({
      'favorites': ['ETHUSDT'], 'activeCollection': 1,
      'collections': [
        {'id': 1, 'name': 'Research', 'symbols': ['AUSDT', 'ETHUSDT', 'BUSDT', 'BTCUSDT']},
      ],
    });
    final draft = watch.draftNamedOrder(1)!;
    expect(draft.symbols, ['BTCUSDT', 'ETHUSDT', 'AUSDT', 'BUSDT']);
    final next = draft.symbols.reversed.toList();
    expect(watch.saveNamedOrder(draft, next), isTrue);
    expect(watch.visible(favoritesOnly: true).map((s) => s.code), ['ETHUSDT', 'BTCUSDT']);
    await watch.pendingWrites;
    final restored = await _open();
    expect(restored.favorites, orderedEquals(next));
    restored.replaceSpotCatalog(const [
      TradeSymbol('AUSDT', 'A', InstrumentKind.crypto, TradeSource.binance,
          spotCatalogAdmitted: true),
    ]);
    expect(restored.visible(favoritesOnly: true).map((s) => s.code), ['AUSDT', 'ETHUSDT', 'BTCUSDT']);
    restored.setSort(WatchlistSort.favoritesFirst);
    expect(restored.visible().map((s) => s.code),
        ['BTCUSDT', 'ETHUSDT', 'AUSDT', 'XAUUSD', 'EURUSD', 'GBPUSD', 'USDJPY']);
    await restored.pendingWrites;
  });

  for (final ar in [false, true]) {
    testWidgets('full watchlist warns and still permits removal ar=$ar', (t) async {
      final watch = await _open({'favorites': [_eth.code, ..._full.skip(1)]});
      final prior = await _storage.read(key: _key);
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        home: Scaffold(body: Preview34MarketsBrowse(
          watch: watch, quotes: const {}, refreshing: false,
          onRefresh: () {}, onChart: (_) => fail('not opening a chart'),
        )),
      ));
      await t.pumpAndSettle();
      Future<void> open(String code) async {
        final item = find.byKey(Key('preview34-markets-watchlists-$code'));
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }
      final toggle = find.byKey(const Key('preview34-markets-watchlist-edit-0'));
      await open('BTCUSDT');
      expect(find.text(ar ? 'القائمة ممتلئة' : 'List full'), findsOneWidget);
      expect(t.widget<PreviewAction>(toggle).onPressed, isNull);
      expect(await _storage.read(key: _key), prior);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await open('ETHUSDT');
      expect(t.widget<PreviewAction>(toggle).onPressed, isNotNull);
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(watch.hasMemberRoom(null), isTrue);
      expect(watch.isFavorite('ETHUSDT'), isFalse);
      expect(t.takeException(), isNull);
    });
  }
}
