import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

class _Preferences extends PineViewportBookmarkStore {
  _Preferences(this.storage);
  final Map<String, String> storage;
  Completer<String?>? delay;
  final reads = <String>[];
  int writes = 0;

  @override
  Future<String?> read(PineViewportBookmarkScope scope) async {
    final key = PineViewportBookmarkStore.key(scope);
    reads.add(key);
    return delay == null ? storage[key] : delay!.future;
  }

  @override
  Future<void> write(PineViewportBookmarkScope scope, String raw) async {
    writes++;
    storage[PineViewportBookmarkStore.key(scope)] = raw;
  }

  @override
  Future<void> delete(PineViewportBookmarkScope scope) async {
    storage.remove(PineViewportBookmarkStore.key(scope));
  }
}

const _scope = (provider: 'BINANCE_SPOT', symbol: 'BTCUSDT', timeframe: '5m');

void main() {
  final fonts = Platform.environment['TRADELAB_VIEW_BOOKMARK_FONT_DIR'];
  if (fonts != null) {
    setUpAll(() async {
      for (final family in [
        'NotoSans-Regular',
        'NotoSansArabic-Regular',
        'sans-serif'
      ]) {
        final name = family == 'sans-serif' ? 'NotoSans-Regular' : family;
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(
                File('$fonts/$name.ttf').readAsBytesSync(),
              ))))
            .load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets(
        'scoped chart axes survive recreation; the finger beats a late read (${ar ? 'ar' : 'en'})',
        (tester) async {
      final storage = <String, String>{};
      var store = _Preferences(storage);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final all = [
        for (var i = 0; i < 178; i++)
          PineChartCandle(
            TradeCandle(
                100.0 + i % 9, 105.0 + i % 9, 98.0 + i % 9, 101.0 + i % 9),
            1710000000000 + i * 300000,
            1710000000000 + (i + 1) * 300000,
          ),
      ];
      var shown = all.take(160).toList();
      Future<void> mount(
          {String symbol = 'BTCUSDT',
          String interval = '5m',
          bool qualified = true}) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(RepaintBoundary(
            key: const Key('bookmark-figure'),
            child: MaterialApp(
              locale: Locale(ar ? 'ar' : 'en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
                  fontFamily: fonts == null ? null : 'NotoSans-Regular',
                  fontFamilyFallback:
                      fonts == null ? null : const ['NotoSansArabic-Regular']),
              debugShowCheckedModeBanner: false,
              home: Scaffold(
                  body: PineWorkspaceChart(
                lanes: const [],
                historicalCandles: shown,
                drawingShelfScope:
                    qualified ? (symbol: symbol, timeframe: interval) : null,
                viewportBookmarkStore: store,
                fullWitnessLabel: 'BINANCE:$symbol · $interval',
                navigationWitness: true,
                drawingWitness: true,
                fillAvailableSpace: true,
              )),
            )));
        await tester.pumpAndSettle();
      }

      final canvas = find.byWidgetPredicate((widget) =>
          widget is CustomPaint &&
          widget.painter is PineWorkspaceCandlePainter);
      Future<void> capture(String stage) async {
        final folder = Platform.environment['TRADELAB_VIEW_BOOKMARK_RENDER'];
        if (folder == null) return;
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('bookmark-figure')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/${ar ? 'ar' : 'en'}-$stage.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      PineWorkspaceCandlePainter painter() =>
          tester.widget<CustomPaint>(canvas).painter! as PineWorkspaceCandlePainter;
      ChartViewport view() => painter().viewport;
      ChartPriceScale price() => painter().scale;
      (double, double, bool, bool) axis() => (
          price().minimum, price().maximum, price().usesLogarithmic, price().inverted);
      Future<void> tap(Finder f) async {
        expect(f, findsOneWidget);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> priceOption(String arLabel, String enLabel) async {
        await tap(find.byTooltip(ar ? 'مقياس السعر' : 'Price scale'));
        await tap(find.text(ar ? arLabel : enLabel));
      }
      Future<void> rulerDrag() async {
        final box = tester.getRect(canvas);
        final grip = await tester.startGesture(box.centerRight.translate(13, 0));
        for (var i = 0; i < 4; i++) {
          await grip.moveBy(const Offset(0, 14));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await grip.up();
        await tester.pumpAndSettle();
      }
      final menu = find.byTooltip(ar ? 'العرض المحفوظ' : 'Saved chart view');
      Future<void> storageAction(String action) async {
        await tap(menu);
        await tap(find.byKey(ValueKey('viewport-bookmark-$action')));
      }

      Future<void> drag(double delta) async {
        final finger = await tester.startGesture(tester.getCenter(canvas));
        for (var i = 0; i < 4; i++) {
          await finger.moveBy(Offset(delta / 4, 0));
          await tester.pump(const Duration(milliseconds: 90));
        }
        await finger.up();
        await tester.pumpAndSettle();
      }

      await mount();
      expect(view().scrollBars, 0);
      await drag(140);
      expect(view().scrollBars, greaterThan(8));
      // Change horizontal zoom with a real two-pointer gesture, not a setter.
      final center = tester.getCenter(canvas);
      final left =
          await tester.startGesture(center.translate(-25, 0), pointer: 21);
      final right =
          await tester.startGesture(center.translate(25, 0), pointer: 22);
      for (var i = 0; i < 5; i++) {
        await left.moveBy(const Offset(-6, 0));
        await right.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 45));
      }
      await right.up();
      await left.up();
      await tester.pumpAndSettle();
      expect(view().barWidth, greaterThan(10));
      await priceOption('لوغاريتمي', 'Logarithmic');
      await priceOption('عكس مقياس السعر', 'Invert price scale');
      expect(price().usesLogarithmic, isTrue);
      expect(price().inverted, isTrue);
      final autoBounds = axis();
      await rulerDrag();
      final manualBounds = axis();
      expect(manualBounds, isNot(autoBounds));
      final selectedPrice = painter().candles[shown.length - 1].close;
      expect(selectedPrice, shown.last.candle.close);
      final heightBefore = price().height;
      await capture('axis-before-recreation');
      await tap(menu);
      await capture('menu');
      await tap(find.byKey(const Key('viewport-bookmark-save')));
      expect(store.writes, 1);
      final key = PineViewportBookmarkStore.key(_scope);
      final saved = PineViewportBookmark.decode(_scope, storage[key]!);
      expect(saved.priceAxis?.manualScale(240)?.height, 240);
      expect(saved.priceAxis?.manualScale(240)?.minimum, manualBounds.$1);
      final oldIndex =
          shown.indexWhere((candle) => candle.openUtcMs == saved.openUtcMs);

      // Reopen with an immutable new renderer and a different source ordinal,
      // but the device-local preference store (not the Flutter state) survives.
      shown = all.skip(7).toList();
      store = _Preferences(storage);
      tester.view.physicalSize = const Size(390, 789);
      await mount();
      final newIndex =
          shown.indexWhere((candle) => candle.openUtcMs == saved.openUtcMs);
      expect(newIndex, oldIndex - 7);
      expect(view().barWidth, saved.spacing);
      expect(axis(), manualBounds);
      expect(price().height, isNot(heightBefore));
      expect(price().price(price().y(104)), closeTo(104, 1e-9));
      expect(painter().candles.last.close, shown.last.candle.close);
      final plotWidth = tester.getSize(canvas).width;
      expect(
          view().chartX(
              index: newIndex, candleCount: shown.length, plotWidth: plotWidth),
          closeTo(saved.xFraction * plotWidth, .1));
      await capture('recreated');
      expect(store.reads, [key]);

      // Delayed storage from a fresh mount cannot overwrite user touch input.
      store = _Preferences(storage)..delay = Completer<String?>();
      await mount();
      expect(view().barWidth, 10);
      await drag(110);
      final user = view();
      store.delay!.complete(storage[key]);
      store.delay = null;
      await tester.pumpAndSettle();
      expect(view(), user);
      expect(price().usesLogarithmic, isFalse);

      // Price-ruler input alone also supersedes a read, without relying on pan.
      store = _Preferences(storage)..delay = Completer<String?>();
      await mount();
      final beforeAxisDrag = axis();
      await rulerDrag();
      final userAxis = axis();
      expect(userAxis, isNot(beforeAxisDrag));
      expect(view().scrollBars, 0);
      store.delay!.complete(storage[key]);
      store.delay = null;
      await tester.pumpAndSettle();
      expect(view().barWidth, 10);
      expect(axis(), userAxis);

      // A user-initiated restore changes the view without disturbing a drawing.
      await tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
      final box = tester.getRect(canvas);
      await tester.tapAt(box.topLeft + const Offset(85, 180));
      await tester.pumpAndSettle();
      await tester.tapAt(box.topLeft + const Offset(170, 285));
      await tester.pumpAndSettle();
      final overlay = find.byWidgetPredicate((widget) =>
          widget is CustomPaint &&
          widget.painter.runtimeType.toString() == '_TrendPainter');
      final dynamic drawingPainter = tester.widget<CustomPaint>(overlay).painter;
      final lines = drawingPainter.lines as List<PineWitnessTrend>;
      expect(lines, hasLength(1));
      await storageAction('restore');
      final dynamic changedPainter =
          tester.widget<CustomPaint>(overlay).painter;
      expect((changedPainter.lines as List<PineWitnessTrend>).single,
          same(lines.single));
      expect(view().barWidth, saved.spacing);
      expect(axis(), manualBounds);

      // The public secure-storage route rejects an invalid replacement
      // before it can overwrite the currently saved record.
      FlutterSecureStorage.setMockInitialValues({key: storage[key]!});
      const secure = PineViewportBookmarkStore();
      const otherScope =
          (provider: 'BINANCE_SPOT', symbol: 'ETHUSDT', timeframe: '5m');
      await expectLater(secure.write(_scope, '{"version":2}'),
          throwsFormatException);
      await expectLater(secure.write(otherScope, storage[key]!),
          throwsFormatException);
      expect(await secure.read(_scope), storage[key]);
      expect(await secure.read(otherScope), isNull);

      // Corruption discovered while restoring never changes the rendered
      // viewport, axis, drawings, or the stored bytes. A later valid restore
      // and scoped deletion remain available.
      final validRaw = storage[key]!;
      final beforeCorrupt = view();
      storage[key] = '{"version":2}';
      await storageAction('restore');
      expect(view(), beforeCorrupt);
      expect(axis(), manualBounds);
      expect(storage[key], '{"version":2}');
      final dynamic corruptPainter =
          tester.widget<CustomPaint>(overlay).painter;
      expect((corruptPainter.lines as List<PineWitnessTrend>).single,
          same(lines.single));
      storage[key] = validRaw;
      await storageAction('restore');
      expect(axis(), manualBounds);

      // An absent saved UTC anchor cannot partially restore the price axis.
      shown = shown.where((c) => c.openUtcMs != saved.openUtcMs).toList();
      await mount();
      expect(view().barWidth, 10);
      expect(price().usesLogarithmic, isFalse);
      expect(price().inverted, isFalse);

      await mount(interval: '15m');
      expect(view().barWidth, 10);
      expect(store.reads.last, endsWith(':BTCUSDT:15m'));
      await mount(symbol: 'ETHUSDT');
      expect(view().barWidth, 10);
      expect(store.reads.last, endsWith(':ETHUSDT:5m'));
      final count = store.reads.length;
      await mount(qualified: false);
      expect(menu, findsNothing);
      expect(store.reads, hasLength(count));
      expect(tester.takeException(), isNull);
    });
  }
}
