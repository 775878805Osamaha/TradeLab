import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

class _FaultShelf extends PineDrawingShelfStore {
  bool failRead = false;
  bool failWrite = false;
  int committed = 0;

  @override
  Future<String?> read(PineDrawingShelfScope scope) async {
    if (failRead) throw StateError('offline');
    return super.read(scope);
  }

  @override
  Future<void> write(PineDrawingShelfScope scope, String value) async {
    if (failWrite) throw StateError('interrupted');
    await super.write(scope, value);
    committed++;
  }
}

void main() {
  final fontPath = Platform.environment['TRADELAB_PINE_SHELF_FONT_DIR'];
  if (fontPath != null) {
    setUpAll(() async {
      for (final font in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
        final loader = FontLoader(font)
          ..addFont(Future.value(
            ByteData.sublistView(File('$fontPath/$font.ttf').readAsBytesSync()),
          ));
        await loader.load();
      }
    });
  }
  final baseline = Platform.environment['TRADELAB_PINE_SHELF_BASELINE'] == '1';
  final candles = List.filled(70, const TradeCandle(110, 160, 90, 120));
  final times = List.generate(70, (i) => 60000 * i);
  const layer = ValueKey('shelf-layer');
  final painterFinder = find.byWidgetPredicate((w) =>
      w is CustomPaint && w.painter.runtimeType.toString() == '_TrendPainter');

  for (final language in ['en', 'ar']) {
    testWidgets(
        'local drawing copy survives remount and cancels safely in $language',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'legacy-drawing-workspace': 'legacy-data',
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final ar = language == 'ar';
      final tools = ar ? 'أدوات الرسم' : 'Drawing tools';
      final restore =
          ar ? 'استعادة الرسومات المحلية' : 'Restore local drawings';
      final save = ar ? 'حفظ الرسومات محليًا' : 'Save drawings locally';
      final cross = ar ? 'خط متقاطع' : 'Cross line';
      final shelf = _FaultShelf();
      var revision = 0;
      Future<void> mount(String? symbol, {bool older = false}) async {
        final pane = Function.apply(PineViewportGesturePane.new, [], {
          #key: ValueKey(revision++),
          #candles: older ? candles.take(20).toList() : candles,
          #revealedOpenUtcMs: older ? times.take(20).toList() : times,
          #plot: (dynamic _, dynamic __, Size ___) =>
              const SizedBox.expand(key: layer),
          #drawingWitness: true,
          if (!baseline) #drawingShelfStore: shelf,
          #seriesIdentity: symbol ?? 'Replay',
          #witnessStyle: const PineViewportWitnessStyle(
              reserveCompactLegend: true, editDrawings: true),
          if (!baseline && symbol != null)
            #drawingShelfScope: (symbol: symbol, timeframe: '5m'),
        }) as Widget;
        final theme = preview34Theme(Brightness.light);
        await tester.pumpWidget(RepaintBoundary(
          key: const ValueKey('shelf-capture'),
          child: MaterialApp(
            key: ValueKey(revision),
            debugShowCheckedModeBanner: false,
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: fontPath == null
                ? theme
                : theme.copyWith(
                    textTheme: theme.textTheme.apply(
                        fontFamily: 'NotoSans-Regular',
                        fontFamilyFallback: const ['NotoSansArabic-Regular']),
                  ),
            home: Scaffold(body: pane),
          ),
        ));
        await tester.pumpAndSettle();
      }

      Future<void> menu() async {
        await tester.tap(find.byTooltip(tools));
        await tester.pumpAndSettle();
      }

      Future<void> choose(String label) async {
        final item = find.text(label);
        expect(item, findsOneWidget);
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> point(Offset pos) async {
        final origin = tester.getTopLeft(find.byKey(layer));
        await tester.tapAt(origin + pos);
        await tester.pumpAndSettle(const Duration(milliseconds: 360));
      }

      PineWitnessTrend first() {
        final dynamic painter =
            tester.widget<CustomPaint>(painterFinder).painter;
        return (painter.lines as List<PineWitnessTrend>).single;
      }

      await mount('BTCUSDT');
      await menu();
      await choose(cross);
      await point(const Offset(185, 180));
      final original = first();
      // Select using the horizontal arm, then drag the intersection and cancel.
      await point(const Offset(80, 180));
      final position =
          tester.getTopLeft(find.byKey(layer)) + const Offset(185, 180);
      final drag = await tester.startGesture(position);
      await drag.moveBy(const Offset(40, 25));
      await tester.pump();
      await drag.moveBy(const Offset(40, 25));
      await tester.pump();
      expect(first().first, isNot(original.first));
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(first(), same(original));

      await menu();
      final folder = Platform.environment['TRADELAB_PINE_SHELF_RENDER'];
      if (folder != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shelf-capture')));
        await tester.runAsync(() async {
          final img = await boundary.toImage();
          try {
            final bytes =
                (await img.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/$language-drawing-tools.png').writeAsBytesSync(bytes
                .buffer
                .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            img.dispose();
          }
        });
      }
      await choose(save);
      await mount('BTCUSDT');
      expect(painterFinder, findsNothing,
          reason: 'new widget has no in-memory tape');
      await menu();
      await choose(restore);
      expect(first().first, original.first);
      expect(first().last, original.last);
      expect(first().kind, original.kind);
      expect(
          await const FlutterSecureStorage()
              .read(key: 'legacy-drawing-workspace'),
          'legacy-data');

      if (!ar && !baseline && folder == null) {
        const scope = (symbol: 'BTCUSDT', timeframe: '5m');
        const storage = FlutterSecureStorage();
        final key = PineDrawingShelfStore.key(scope);
        final prior = (await shelf.read(scope))!;
        final visible = first();
        Future<void> drainNotice() async {
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
        await drainNotice();
        shelf.failRead = true;
        await menu();
        await choose(save);
        shelf.failRead = false;
        expect(await shelf.read(scope), prior);
        await drainNotice();
        await storage.write(key: key, value: '{');
        await menu();
        await choose(save);
        expect(await shelf.read(scope), '{');
        await drainNotice();
        await storage.write(key: key, value: prior);
        shelf.failWrite = true;
        await menu();
        await choose(save);
        await choose('Overwrite');
        shelf.failWrite = false;
        expect(await shelf.read(scope), prior);
        await drainNotice();
        for (final saving in [true, false]) {
          await menu();
          await choose(saving ? save : restore);
          await storage.write(key: key, value: ' $prior');
          await choose(saving ? 'Overwrite' : 'Restore');
          expect(find.text('Saved drawings changed. Retry'), findsOneWidget);
          expect(first(), same(visible));
          expect(await shelf.read(scope), ' $prior');
          await storage.write(key: key, value: prior);
          await drainNotice();
        }
        expect(shelf.committed, 1);
        await menu();
        await choose(save);
        await choose('Overwrite');
        expect(shelf.committed, 2);
        await mount('BTCUSDT');
        await menu();
        await choose(restore);
        expect(first().first, original.first);
      }
      await mount('BTCUSDT', older: true);
      await menu();
      await choose(restore);
      expect(painterFinder, findsNothing,
          reason: 'unrevealed anchors cannot leak');
      expect(
          find.text(ar
              ? 'حمّل الشموع الأصلية أولًا'
              : 'Load the original candles first'),
          findsOneWidget);

      await mount('ETHUSDT');
      await menu();
      await choose(restore);
      expect(painterFinder, findsNothing, reason: 'the shelf is symbol-scoped');
      await mount(null);
      await menu();
      expect(find.text(restore), findsNothing,
          reason: 'Replay has no local shelf');
      expect(tester.takeException(), isNull);
    });
  }
}
