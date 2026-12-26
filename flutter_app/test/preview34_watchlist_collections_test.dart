import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/watchlist_controller.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_watchlist_collections.dart';

Finder k(Object value) => find.byKey(switch (value) {
      final String label => ValueKey<String>(label),
      (final String action, final int id) =>
        ValueKey<(String, int)>((action, id)),
      _ => throw ArgumentError.value(value),
    });

Future<void> capture(WidgetTester tester, String name) async {
  final folder = Platform.environment['TRADELAB_NAMED_LIST_RENDER'];
  if (folder == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(k('capture'));
  final png = await tester.runAsync(() async {
    final canvas = await boundary.toImage(pixelRatio: 1);
    try {
      return await canvas.toByteData(format: ui.ImageByteFormat.png);
    } finally {
      canvas.dispose();
    }
  });
  File('$folder/$name.png').writeAsBytesSync(png!.buffer.asUint8List(
    png.offsetInBytes,
    png.lengthInBytes,
  ));
}

void main() {
  setUpAll(() async {
    final realFonts = Platform.environment['TRADELAB_NAMED_LIST_FONT_DIR'];
    for (final (family, file) in [
      ('CollectionLatin', 'TradeLabWitnessSans-Regular.ttf'),
      ('CollectionArabic', 'TradeLabWitnessArabic-Regular.ttf'),
    ]) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(
          File(realFonts == null
                  ? 'test/fixtures/fonts/$file'
                  : '$realFonts/${family == 'CollectionArabic' ? 'NotoSansArabic-Regular.ttf' : 'NotoSans-Regular.ttf'}')
              .readAsBytesSync(),
        )));
      await loader.load();
    }
  });
  test('watchlist copies reject foreign and exhausted drafts', () async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final a = WatchlistController(preferenceKey: 'draft-a');
    final b = WatchlistController(preferenceKey: 'draft-b');
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final id = a.createCollection('Original')!;
    final draft = a.draftCollectionCopy(id)!;
    expect(b.copyCollection(draft, 'Foreign'), isNull);
    expect(a.copyCollection(draft, 'original'), isNull);
    for (var i = 1; i < WatchlistController.maxCollections; i++) {
      expect(a.createCollection('List $i'), isNotNull);
    }
    expect(a.draftCollectionCopy(id), isNull);
    expect(a.copyCollection(draft, 'At limit'), isNull);
    expect(a.collections.length, WatchlistController.maxCollections);
    expect(b.collections, isEmpty);
    await a.pendingWrites;
  });

  for (final (ar, width) in [(true, 240.0), (false, 320.0)]) {
    testWidgets('named watchlist copy is exact and stays unselected: $ar',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 670);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      final source = ar ? 'متابعة اليوم' : 'Daily scan';
      final copy = ar ? 'مراقبة تجريبية' : 'Working copy';
      final sourceId = watch.createCollection(source)!;
      watch.toggleFavorite('BTCUSDT');
      watch.toggleFavorite('ETHUSDT');
      expect(watch.saveNamedOrder(
        watch.draftNamedOrder(sourceId)!, ['ETHUSDT', 'BTCUSDT'],
      ), isTrue);
      final routeResults = <bool>[];
      await tester.pumpWidget(MaterialApp(
        theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
          fontFamily: ar ? 'CollectionArabic' : 'CollectionLatin',
          fontFamilyFallback: const ['CollectionLatin', 'CollectionArabic'],
        ),
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.25),
          ),
          child: child!,
        ),
        home: Builder(builder: (context) => Scaffold(body: TextButton(
          onPressed: () async => routeResults.add(
            await showPreviewWatchlistCollections(context, watch),
          ),
          child: const Text('Manage test watchlists'),
        ))),
      ));
      Future<void> tap(Object key) async {
        final target = k(key);
        await tester.ensureVisible(target);
        expect(target.hitTestable(), findsOneWidget, reason: '$key');
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      Future<void> beginCopy() async {
        await tap(('preview34-watchlist-edit', sourceId));
        await tap('preview34-watchlist-copy');
        expect(k('preview34-watchlist-copy-source'), findsOneWidget);
      }
      Future<void> submit(String name) async {
        await tester.enterText(k('preview34-watchlist-name'), name);
        await tap('preview34-watchlist-save-name');
      }

      await tester.tap(find.text('Manage test watchlists'));
      await tester.pumpAndSettle();
      await beginCopy();
      await submit(source);
      expect(find.text(ar ? 'أدخل اسمًا صالحًا وغير مكرر.' : 'Use a unique, valid name.'),
          findsOneWidget);
      expect(watch.collections, hasLength(1));
      watch.renameCollection(sourceId, '$source 2');
      await tester.pumpAndSettle();
      await submit(copy);
      expect(k('preview34-watchlist-copy-stale'), findsOneWidget);
      expect(watch.collections, hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await beginCopy();
      await submit(copy);
      expect(watch.collections, hasLength(2));
      expect(watch.activeCollectionId, sourceId);
      expect(routeResults, isEmpty);
      final copyId = watch.collections.singleWhere((list) => list.name == copy).id;
      expect(copyId, isNot(sourceId));
      expect(watch.collections.singleWhere((list) => list.id == copyId).symbols.toList(),
          ['ETHUSDT', 'BTCUSDT']);

      await tap(('preview34-watchlist-collection', copyId));
      expect(routeResults, [true]);
      expect(watch.activeCollectionId, copyId);
      expect(watch.draftNamedOrder(copyId)!.symbols, ['ETHUSDT', 'BTCUSDT']);
      await watch.pendingWrites;
      final restored = WatchlistController();
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.activeCollectionId, copyId);
      expect(restored.draftNamedOrder(copyId)!.symbols, ['ETHUSDT', 'BTCUSDT']);
      restored.toggleFavorite('BTCUSDT');
      expect(restored.favorites, {'ETHUSDT'});
      expect(restored.collections.singleWhere((list) => list.id == sourceId).symbols.toList(),
          ['ETHUSDT', 'BTCUSDT']);
      restored.selectCollection(sourceId);
      expect(restored.draftNamedOrder(sourceId)!.symbols, ['ETHUSDT', 'BTCUSDT']);
      await restored.pendingWrites;
      expect(tester.takeException(), isNull);
    });
  }

  for (final ar in [false, true]) {
    testWidgets(
        '320dp named watchlist create, membership, rename, cancel and remove: $ar',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final watch = WatchlistController();
      addTearDown(watch.dispose);
      final selected = <String>[];
      final theme = preview34Theme(
        ar ? Brightness.dark : Brightness.light,
        fontFamily: ar ? 'CollectionArabic' : 'CollectionLatin',
        fontFamilyFallback: const ['CollectionLatin', 'CollectionArabic'],
      );
      await tester.pumpWidget(RepaintBoundary(
          key: const Key('capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: Locale(ar ? 'ar' : 'en'),
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
                body: Preview34Markets(
              watch: watch,
              quotes: const {},
              refreshing: false,
              onRefresh: () {},
              onSelected: (symbol) => selected.add(symbol.code),
            )),
          )));
      await tester.pumpAndSettle();

      Future<void> tap(Object key) async {
        final target = k(key);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> lists() async {
        await tap('preview34-market-sort');
        await tap('preview34-market-watchlists');
      }

      final firstName = ar ? 'جلسة نيويورك' : 'New York';
      final editedName = ar ? 'سوق المساء' : 'Evening market';
      await tap('preview34-watchlist-switcher');
      await tap('preview34-watchlist-new');
      await tester.enterText(k('preview34-watchlist-name'), firstName);
      await tap('preview34-watchlist-save-name');
      final id = watch.activeCollectionId!;
      expect(find.text(firstName), findsOneWidget);
      expect(watch.favorites, isEmpty);
      await tap(
          'preview34-market-clear-filters'); // Browse without changing the list.
      await tester.enterText(find.byType(TextField), 'ETHUSDT');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tap('preview34-favorite-ETHUSDT');
      expect(watch.favorites, {'ETHUSDT'});

      await lists();
      await capture(tester, ar ? 'ar-list-panel' : 'en-list-panel');
      await tap(('preview34-watchlist-edit', id));
      await tap('preview34-watchlist-rename');
      await tester.enterText(k('preview34-watchlist-name'), editedName);
      await tap('preview34-watchlist-save-name');
      await tap(('preview34-watchlist-collection', id));
      expect(find.text(editedName), findsOneWidget);
      expect(k('market-ETHUSDT'), findsOneWidget);
      expect(k('market-BTCUSDT'), findsNothing);
      await capture(tester, ar ? 'ar-active-list' : 'en-active-list');
      await tap('market-ETHUSDT');
      expect(selected, ['ETHUSDT']);

      await lists();
      await tap(('preview34-watchlist-edit', id));
      await tap('preview34-watchlist-remove');
      await tester.tap(find.text(ar ? 'إلغاء' : 'Cancel').last);
      await tester.pumpAndSettle();
      expect(watch.activeCollectionId, id);
      await tap(('preview34-watchlist-edit', id));
      await tap('preview34-watchlist-remove');
      await tap('preview34-watchlist-confirm-remove');
      await tap('preview34-watchlist-default');
      expect(watch.activeCollectionId, isNull);
      expect(watch.favorites, {'XAUUSD', 'EURUSD'});
      expect(watch.collections, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final ar in [false, true]) {
    testWidgets('named Watchlist manual order uses compact actions, cancel and restart: $ar',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(240, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final initial = WatchlistController();
      addTearDown(initial.dispose);
      final group = initial.createCollection(ar ? 'قائمة العقود' : 'Research pairs')!;
      initial.toggleFavorite('ETHUSDT');
      initial.toggleFavorite('BTCUSDT');
      await initial.pendingWrites;
      var opens = 0, refreshes = 0;

      Future<void> mount(WatchlistController watch) async {
        await tester.pumpWidget(RepaintBoundary(
          key: const Key('capture'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: ar ? 'CollectionArabic' : 'CollectionLatin',
              fontFamilyFallback: const ['CollectionLatin', 'CollectionArabic']),
            locale: Locale(ar ? 'ar' : 'en'),
            supportedLocales: const [Locale('en'), Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)),
              child: child!,
            ),
            home: Scaffold(body: Preview34Markets(
              watch: watch, quotes: const {}, refreshing: false,
              onRefresh: () => refreshes++, onSelected: (_) => opens++,
            )),
          ),
        ));
        await tester.pumpAndSettle();
      }

      Future<void> tap(Object target) async {
        final control = k(target);
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        expect(control.hitTestable(), findsOneWidget, reason: '$target');
        await tester.tap(control);
        await tester.pumpAndSettle();
      }
      Future<void> order() async {
        await tap('preview34-watchlist-switcher');
        await tap(('preview34-watchlist-edit', group));
        await tap('preview34-watchlist-order');
      }
      double y(String type, String code) =>
          tester.getTopLeft(k('preview34-$type-$code')).dy;
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await mount(initial);
      expect(y('market-row', 'BTCUSDT'), lessThan(y('market-row', 'ETHUSDT')));
      await order();
      final up = k('preview34-watchlist-order-up-ETHUSDT');
      for (final width in [240.0, 360.0, 240.0]) {
        tester.view.physicalSize = Size(width, 700);
        await tester.pumpAndSettle();
        expect(tester.getSize(up), const Size(44, 44));
        final bounds = tester.getRect(up);
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(width));
        expect(up.hitTestable(), findsOneWidget);
        expect(y('watchlist-order-row', 'BTCUSDT'), lessThan(y('watchlist-order-row', 'ETHUSDT')));
      }
      await tap('preview34-watchlist-order-up-ETHUSDT');
      expect(y('watchlist-order-row', 'ETHUSDT'), lessThan(y('watchlist-order-row', 'BTCUSDT')));
      await tap('preview34-watchlist-order-cancel');
      await back();
      expect(y('market-row', 'BTCUSDT'), lessThan(y('market-row', 'ETHUSDT')));

      await order();
      await tap('preview34-watchlist-order-up-ETHUSDT');
      await capture(tester, 'TradeLab-WatchlistOrder-${ar ? 'ar' : 'en'}-Editor-Linux');
      await tap('preview34-watchlist-order-save');
      await back();
      expect(y('market-row', 'ETHUSDT'), lessThan(y('market-row', 'BTCUSDT')));
      expect(initial.activeCollectionId, group);

      // A proposal must not overwrite a changed collection while the picker
      // is on top of it, even if the otherwise-valid gesture was already made.
      await order();
      await tap('preview34-watchlist-order-down-ETHUSDT');
      initial.toggleFavorite('USDJPY');
      await tester.pumpAndSettle();
      await tap('preview34-watchlist-order-save');
      expect(k('preview34-watchlist-order-stale'), findsOneWidget);
      await tap('preview34-watchlist-order-cancel');
      await back();
      expect(initial.favorites, {'ETHUSDT', 'BTCUSDT', 'USDJPY'});
      await initial.pendingWrites;

      await tester.pumpWidget(const SizedBox.shrink());
      final restored = WatchlistController();
      addTearDown(restored.dispose);
      await restored.load();
      await mount(restored);
      expect(restored.activeCollectionId, group);
      expect(y('market-row', 'ETHUSDT'), lessThan(y('market-row', 'BTCUSDT')));
      expect(y('market-row', 'BTCUSDT'), lessThan(y('market-row', 'USDJPY')));
      await capture(tester, 'TradeLab-WatchlistOrder-${ar ? 'ar' : 'en'}-Restored-Linux');
      expect(opens, 0);
      expect(refreshes, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
