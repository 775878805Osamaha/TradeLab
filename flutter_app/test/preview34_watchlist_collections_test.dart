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
}
