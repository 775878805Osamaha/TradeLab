import 'dart:async';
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
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

class _ControlledStore extends PineDrawingRailStore {
  Completer<String?>? pending;
  String? value;
  int writes = 0;
  bool fail = false;

  @override
  Future<String?> read() async => pending == null ? value : pending!.future;
  @override
  Future<void> write(String payload) async {
    writes++;
    if (fail) throw StateError('controlled storage rejection');
    value = payload;
  }
}

const _storage = FlutterSecureStorage();
const _captureKey = Key('rail-favorites-evidence');
final _output = Platform.environment['TRADELAB_RAIL_FAVORITES_EVIDENCE'];
final _fontRoot = Platform.environment['TRADELAB_DIRECTION_FONT_DIR'];

Future<void> evidence(WidgetTester t, String name) async {
  final folder = _output;
  if (folder == null) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  await t.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      Directory(folder).createSync(recursive: true);
      File('$folder/$name.png').writeAsBytesSync(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

Finder key(String id) => find.byKey(ValueKey(id));

Widget app({
  required bool ar,
  String symbol = 'BTCUSDT',
  bool eligible = true,
  PineDrawingRailStore store = const PineDrawingRailStore(),
}) => RepaintBoundary(
  key: _captureKey,
  child: MaterialApp(
    locale: Locale(ar ? 'ar' : 'en'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: preview34Theme(
      Brightness.light,
      fontFamily: _fontRoot == null ? null : 'NotoSans-Regular',
      fontFamilyFallback: _fontRoot == null
          ? null
          : const ['NotoSansArabic-Regular'],
    ),
    home: Scaffold(
      body: PineWorkspaceChart(
        navigationWitness: true,
        drawingWitness: true,
        fillAvailableSpace: true,
        fullWitnessLabel: 'BINANCE:$symbol · 5m',
        drawingShelfScope: eligible ? (symbol: symbol, timeframe: '5m') : null,
        drawingRailStore: store,
        lanes: const [],
        historicalCandles: [
          for (var i = 0; i < 130; i++)
            PineChartCandle(
              TradeCandle(
                100.0 + i % 8,
                108.0 + i % 8,
                96.0 + i % 8,
                103.0 + i % 8,
              ),
              1710000000000 + i * 300000,
              1710000000000 + (i + 1) * 300000,
            ),
        ],
      ),
    ),
  ),
);

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t, bool ar) async {
  await tap(t, find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
  await tap(t, key('drawing-toggle-mobile-rail'));
}

/// Place anchors on actual visible candle centres, not on the ruler or
/// future-space portions of the enclosing widget.
Future<void> placeVisibleDrawing(WidgetTester t, Finder tool) async {
  await t.ensureVisible(tool);
  await t.pumpAndSettle();
  expect(tool.hitTestable(), findsOneWidget);
  await t.tap(tool.hitTestable());
  await t.pumpAndSettle();
  expect(t.widget<PreviewAction>(tool).selected, isTrue);
  final ruler = key('pine-witness-rulers');
  final rulerPainter = t.widget<CustomPaint>(ruler).painter as dynamic;
  final plot = rulerPainter.plot as Size;
  final viewport = rulerPainter.viewport as dynamic;
  final count = rulerPainter.count as int;
  final visible = <double>[
    for (var i = 0; i < count; i++)
      viewport.chartX(index: i, plotWidth: plot.width, candleCount: count)
          as double,
  ].where((x) => x > 8 && x < plot.width - 8).toList();
  expect(visible.length, greaterThan(4));
  final origin = t.getTopLeft(ruler);
  await t.tapAt(
    origin + Offset(visible[visible.length ~/ 4], plot.height * .62),
  );
  await t.pumpAndSettle(const Duration(milliseconds: 350));
  await t.tapAt(
    origin + Offset(visible[visible.length ~/ 2], plot.height * .35),
  );
  await t.pumpAndSettle(const Duration(milliseconds: 350));
}

void mobile(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  if (_fontRoot != null) {
    setUpAll(() async {
      for (final family in [
        'NotoSans-Regular',
        'NotoSansArabic-Regular',
        'sans-serif',
      ]) {
        final file = family == 'sans-serif' ? 'NotoSans-Regular' : family;
        await (FontLoader(family)..addFont(
              Future.value(
                ByteData.sublistView(
                  File('$_fontRoot/$file.ttf').readAsBytesSync(),
                ),
              ),
            ))
            .load();
      }
    });
  }
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('favorites use an explicit local allowlist and distinguish empty', () {
    const codecEmpty = '{"version":1,"favorites":[]}';
    expect(PineDrawingRailFavorites.decode(codecEmpty), isEmpty);
    expect(PineDrawingRailFavorites.encode([]), codecEmpty);
    const sequence = [
      PineWitnessDrawingKind.ray,
      PineWitnessDrawingKind.trendAngle,
    ];
    expect(
      PineDrawingRailFavorites.decode(
        PineDrawingRailFavorites.encode(sequence),
      ),
      sequence,
    );
    for (final invalid in [
      '{"version":1.0,"favorites":[]}',
      '{"version":1,"favorites":["ray","ray"]}',
      '{"version":1,"favorites":["anchoredVwap"]}',
      '{"version":1,"favorites":[true]}',
      '{"version":1,"favorites":[],"account":"not permitted"}',
      '{"version":1,"favorites":[' + List.filled(60, '"ray"').join(',') + ']}',
      List.filled(300, 'ش').join(),
    ]) {
      expect(
        () => PineDrawingRailFavorites.decode(invalid),
        throwsFormatException,
      );
    }
  });

  for (final ar in [true, false]) {
    testWidgets(
      'ordered favorites survive recreate and dispatch a real tool (ar=$ar)',
      (t) async {
        mobile(t, Size(ar ? 320 : 390, 760));
        await t.pumpWidget(app(ar: ar));
        await t.pumpAndSettle();
        final chart = find.byType(PineViewportGesturePane);
        final original = t.element(chart);
        await open(t, ar);
        final rail = key('drawing-mobile-rail');
        Finder visibleInRail(String id) =>
            find.descendant(of: rail, matching: key('drawing-rail-$id'));
        expect(
          t.widget<PreviewAction>(visibleInRail('customize')).onPressed,
          isNotNull,
          reason: 'completed prior writes must not block a newly mounted rail',
        );
        await tap(t, visibleInRail('customize'));
        expect(
          key('drawing-rail-favorites-apply').hitTestable(),
          findsOneWidget,
        );
        await tap(t, key('drawing-rail-favorite-trend'));
        await tap(t, key('drawing-rail-favorite-trendAngle'));
        await tap(t, key('drawing-rail-up-trendAngle'));
        expect(
          key('drawing-rail-favorites-apply').hitTestable(),
          findsOneWidget,
        );
        await evidence(
          t,
          ar ? 'ar-favorites-settings-linux' : 'en-favorites-settings-linux',
        );
        await tap(t, key('drawing-rail-favorites-apply'));
        expect(t.element(chart), same(original));
        expect(visibleInRail('trend'), findsNothing);
        final raw = await _storage.read(key: PineDrawingRailStore.key);
        final favoriteKinds = PineDrawingRailFavorites.decode(raw!);
        expect(favoriteKinds, isNot(contains(PineWitnessDrawingKind.trend)));
        expect(
          favoriteKinds[favoriteKinds.length - 2],
          PineWitnessDrawingKind.trendAngle,
        );
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await t.pumpWidget(app(ar: ar));
        await t.pumpAndSettle();
        await open(t, ar);
        await placeVisibleDrawing(t, visibleInRail('trendAngle'));
        final drawing = find.byWidgetPredicate(
          (worker) =>
              worker is CustomPaint &&
              worker.painter.runtimeType.toString() == '_TrendPainter',
        );
        final rendered =
            (t.widget<CustomPaint>(drawing).painter as dynamic).lines
                as List<PineWitnessTrend>;
        expect(rendered.map((d) => d.kind), [
          PineWitnessDrawingKind.trendAngle,
        ]);
        await evidence(
          t,
          ar ? 'ar-favorites-drawing-linux' : 'en-favorites-drawing-linux',
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final ar in [true, false]) {
    testWidgets('filters real tools and pins advanced geometry (ar=$ar)', (
      t,
    ) async {
      mobile(t, const Size(320, 760));
      await t.pumpWidget(app(ar: ar));
      await t.pumpAndSettle();
      await open(t, ar);
      await tap(t, key('drawing-rail-customize'));
      final search = key('drawing-rail-favorites-search');
      await t.enterText(search, ar ? 'صُنْدُوق غَان' : ' GANN   BOX ');
      await t.pumpAndSettle();
      expect(key('drawing-rail-favorites-row-gannBox'), findsOneWidget);
      expect(key('drawing-rail-favorites-row-fibonacci'), findsNothing);

      final shapes = key('drawing-rail-group-shapes');
      await t.scrollUntilVisible(
        shapes,
        90,
        scrollable: find.descendant(
          of: key('drawing-rail-favorites-categories'),
          matching: find.byType(Scrollable),
        ),
      );
      await tap(t, shapes);
      expect(
        find.text(ar ? 'لا توجد أدوات مطابقة' : 'No matching tools'),
        findsOneWidget,
      );
      await tap(t, key('drawing-rail-group-fibGann'));
      await tap(t, key('drawing-rail-favorite-gannBox'));
      await tap(t, key('drawing-rail-favorites-apply'));
      final raw = await _storage.read(key: PineDrawingRailStore.key);
      expect(
        PineDrawingRailFavorites.decode(raw!).last,
        PineWitnessDrawingKind.gannBox,
      );
      await placeVisibleDrawing(t, key('drawing-rail-gannBox'));
      final painted = t.widget<CustomPaint>(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() == '_TrendPainter',
        ),
      );
      final drawings =
          (painted.painter as dynamic).lines as List<PineWitnessTrend>;
      expect(drawings.map((d) => d.kind), [PineWitnessDrawingKind.gannBox]);
      await evidence(t, ar ? 'ar-gann-rail-linux' : 'en-gann-rail-linux');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'retired read and failed draft do not replace saved favorite state',
    (t) async {
      mobile(t, const Size(320, 760));
      final store = _ControlledStore()..pending = Completer<String?>();
      await t.pumpWidget(app(ar: false, store: store));
      await t.pumpAndSettle();
      await open(t, false);
      expect(
        t.widget<PreviewAction>(key('drawing-rail-customize')).onPressed,
        isNull,
      );
      await t.pumpWidget(
        app(ar: false, symbol: 'ETHUSDT', eligible: false, store: store),
      );
      await t.pumpAndSettle();
      store.pending!.complete(PineDrawingRailFavorites.encode([]));
      store.pending = null;
      await t.pumpAndSettle();
      expect(key('drawing-mobile-rail'), findsNothing);
      expect(store.writes, 0);
      await t.pumpWidget(app(ar: false, store: store));
      await t.pumpAndSettle();
      await open(t, false);
      expect(key('drawing-rail-trend'), findsOneWidget);
      await tap(t, key('drawing-rail-customize'));
      await tap(t, key('drawing-rail-favorite-trend'));
      await tap(t, key('drawing-rail-favorites-cancel'));
      expect(key('drawing-rail-trend'), findsOneWidget);
      expect(store.writes, 0);
      store.fail = true;
      await tap(t, key('drawing-rail-customize'));
      await tap(t, key('drawing-rail-favorite-trend'));
      await tap(t, key('drawing-rail-favorites-apply'));
      expect(key('drawing-rail-trend'), findsOneWidget);
      expect(store.writes, 1);
      expect(store.value, isNull);
      expect(t.takeException(), isNull);
    },
  );
}
