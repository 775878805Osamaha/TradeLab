import 'dart:io';
import 'dart:ui' as ui;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

Finder key(String id) => find.byKey(Key(id));

PreviewFixture fixture(TradeSymbol symbol, String frame) => PreviewFixture(
  'Synthetic closed candles', 'BINANCE:${symbol.code}', frame,
  [
    for (var i = 0; i < 90; i++)
      PineChartCandle(TradeCandle(100.0 + i % 7, 105.0 + i % 7,
        98.0 + i % 7, 101.0 + i % 7, sourceVolume: 1), i * 300000, (i + 1) * 300000)
  ], const [], null,
);

void main() {
  final evidence = Platform.environment['TRADELAB_WATCH_RESUME_EVIDENCE'];
  if (evidence != null) {
    setUpAll(() async {
      for (final alias in ['NotoSans-Regular','NotoSansArabic-Regular','sans-serif']) {
        final font = alias == 'sans-serif' ? 'NotoSans-Regular' : alias;
        final bytes = File('/usr/share/fonts/truetype/noto/$font.ttf').readAsBytesSync();
        await (FontLoader(alias)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets('same Spot Watchlist row returns to the mounted chart ar=$ar', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 748);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      FlutterSecureStorage.setMockInitialValues({
        'tradelab-preview34-watchlist-v1': jsonEncode({
          'version': 1, 'favorites': ['BTCUSDT','ETHUSDT'],
          'collections': [], 'activeCollection': null, 'nextCollectionId': 1,
        }),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final locale = Locale(ar ? 'ar' : 'en');
      final loads = <(TradeSource, String, String)>[];
      const capture = Key('watchlist-spot-resume-evidence');
      await t.pumpWidget(RepaintBoundary(key: capture, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: evidence == null ? null : preview34Theme(Brightness.light,
          fontFamily: 'NotoSans-Regular', fontFamilyFallback: const ['NotoSansArabic-Regular']),
        locale: locale, supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Preview34Shell(
          dark: false, onDark: (_) {}, locale: locale, onLocale: (_) {},
          statsLoader: (_) async => throw const FormatException('No quote fixture'),
          marketLoader: (symbol, frame) async {
            loads.add((symbol.source, symbol.code, frame));
            return fixture(symbol, frame);
          },
        ),
      )));
      await t.pumpAndSettle();
      Future<void> screenshot(String stage) async {
        if (evidence == null || !ar) return;
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await t.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$evidence/TradeLab-WatchlistSpot-$stage-ar-Linux.png')
                .writeAsBytesSync(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      final pane = find.byType(PineViewportGesturePane).hitTestable();
      final plot = find.byWidgetPredicate((widget) =>
        widget is CustomPaint && widget.painter is PineWorkspaceCandlePainter).hitTestable();
      final overlay = find.byWidgetPredicate((widget) => widget is CustomPaint &&
        widget.painter.runtimeType.toString() == '_TrendPainter');
      final ruler = key('pine-witness-rulers');
      Future<void> tap(Finder target) async {
        expect(target, findsOneWidget);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }
      PineWorkspaceCandlePainter painter() =>
        t.widget<CustomPaint>(plot).painter! as PineWorkspaceCandlePainter;
      List<PineWitnessTrend> drawings() =>
        (t.widget<CustomPaint>(overlay).painter as dynamic).lines as List<PineWitnessTrend>;

      final originalPane = t.element(pane);
      final drag = await t.startGesture(t.getCenter(plot));
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(30, 0));
        await t.pump(const Duration(milliseconds: 100));
      }
      await drag.up();
      await t.pumpAndSettle();
      expect(painter().viewport.scrollBars, greaterThan(5));
      await tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
      final bounds = t.getRect(ruler);
      for (final (x, y) in [(.28,.35), (.62,.63)]) {
        await t.tapAt(bounds.topLeft + Offset(bounds.width*x, bounds.height*y));
        await t.pump(const Duration(milliseconds: 20));
      }
      final drawing = drawings().single;
      final viewport = painter().viewport;
      expect(loads, [(TradeSource.binance,'BTCUSDT','5m')]);

      await tap(key('preview34-tab-0'));
      await screenshot('watchlist');
      await tap(key('preview34-market-open-BTCUSDT').hitTestable());
      expect(t.element(pane), same(originalPane));
      expect(painter().viewport, viewport);
      expect(drawings().single, same(drawing));
      expect(loads, hasLength(1));
      await screenshot('same-chart');

      await tap(key('preview34-tab-0'));
      await tap(key('preview34-tab-1'));
      expect(t.element(pane), same(originalPane));
      expect(painter().viewport, viewport);
      expect(drawings().single, same(drawing));
      expect(loads, hasLength(1));

      await tap(key('preview34-tab-0'));
      await tap(key('preview34-market-open-ETHUSDT').hitTestable());
      expect(loads.last, (TradeSource.binance,'ETHUSDT','5m'));
      expect(loads, hasLength(2));
      expect(t.element(pane), isNot(same(originalPane)));
      expect(painter().viewport.scrollBars, 0);
      expect(overlay, findsNothing);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('same-frame symbol intents start only the latest load', (t) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final calls = <String>[];
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true, symbols: symbols, onAccount: () {}, onImmersive: (_) {},
      loadMarket: (symbol, frame) async {
        calls.add(symbol.code);
        return fixture(symbol, frame);
      },
    ))));
    await t.pumpAndSettle();
    const other = TradeSymbol('SOLUSDT', 'Solana', InstrumentKind.crypto, TradeSource.binance);
    symbols.value = other;
    symbols.value = null;
    symbols.value = tradeSymbols.firstWhere((s) => s.code == 'ETHUSDT');
    symbols.value = null;
    await t.pumpAndSettle();
    expect(calls, ['BTCUSDT','ETHUSDT']);
    expect(t.takeException(), isNull);
  });
}
