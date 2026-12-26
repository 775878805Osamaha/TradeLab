// Host geometry only. The reference has no reliable density, insets,
// broker history or version metadata. Never promote this to a pixel score.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final family in ['Sans', 'Arabic']) {
      final font = File('test/fixtures/fonts/TradeLabWitness$family-Regular.ttf');
      final data = ByteData.sublistView(font.readAsBytesSync());
      await (FontLoader('Witness$family')..addFont(Future.value(data))).load();
      if (family == 'Sans') {
        // Axis labels use this platform alias directly, independent of theme.
        await (FontLoader('sans-serif')..addFont(Future.value(data))).load();
      }
    }
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('size the actual chart shell and opened drawing rail $lang', (t) async {
      const density = 864 / 400;
      t.view.devicePixelRatio = density;
      t.view.physicalSize = const Size(864, 1536);
      t.view.padding = const FakeViewPadding(top: 52, bottom: 36);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetPadding);
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final locale = Locale(lang);
      await t.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('ar'), Locale('en')],
        locale: locale,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.dark, fontFamily: 'WitnessSans',
            fontFamilyFallback: const ['WitnessArabic']),
        home: Preview34Shell(
          dark: true, locale: locale, onDark: (_) {}, onLocale: (_) {},
          marketLoader: (symbol, _) async => PreviewFixture(
            'Geometry', 'BINANCE:${symbol.code}', '5', [
              for (var i = 0; i < 120; i++)
                PineChartCandle(
                  TradeCandle(4000.0 + i % 10, 4003.0 + i % 10,
                      3998.0 + i % 10, 4001.0 + i % 10, sourceVolume: 100),
                  1735689600000 + 300000 * i, 1735689600000 + 300000 * (i + 1)),
            ], const [], null,
          ),
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String name) => find.byKey(Key(name));
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      await tap(key('preview34-tab-1'));
      final plot = t.getRect(find.byWidgetPredicate((w) =>
          w is CustomPaint && w.painter is PineWorkspaceCandlePainter));
      final all = t.getRect(key('pine-witness-rulers'));
      final toolbar = t.getRect(key('preview34-symbol'));
      final nav = t.getRect(key('preview34-bottom-bar'));
      final slot = t.getRect(key('preview34-canvas-area'));
      final pane = t.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane));
      final chrome = pane.witnessStyle!.chrome!;
      final price = chrome.text('8,888.88', Colors.white, strong: true);
      expect(all.right - plot.right, greaterThanOrEqualTo(price.width + 13));
      price.dispose();
      expect((all.bottom - plot.bottom) * density, closeTo(50, 1));
      expect(nav.left * density, closeTo(14, 1));
      expect(nav.width * density, closeTo(835, 2));
      expect(nav.height * density, closeTo(126, 1));
      for (final tab in [0, 1, 2, 3, 4]) {
        final target = t.getRect(key('preview34-tab-$tab'));
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
      }
      expect(plot.right, lessThan(all.right));
      expect(plot.bottom, lessThan(all.bottom));
      expect(all.bottom, lessThanOrEqualTo(toolbar.top + .01));
      expect(toolbar.bottom, lessThanOrEqualTo(nav.top + .01));
      expect(t.takeException(), isNull);
      // An injected market fixture is intentionally ineligible for the
      // persistent shelf. Measure the rail separately at the real slot size
      // using the existing scoped workspace. Do not weaken the route guard.
      final chart = t.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      final history = chart.historicalCandles;
      await t.pumpWidget(MaterialApp(
        supportedLocales: const [Locale('ar'), Locale('en')],
        locale: locale, localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.dark, fontFamily: 'WitnessSans',
            fontFamilyFallback: const ['WitnessArabic']),
        home: Scaffold(body: Stack(children: [
          Positioned.fromRect(rect: slot, child: PineWorkspaceChart(
            historicalCandles: history, lanes: const [],
            fullWitnessLabel: 'BINANCE:BTCUSDT · 5m',
            drawingShelfScope: (symbol: 'BTCUSDT', timeframe: '5m'),
            navigationWitness: true, drawingWitness: true, fillAvailableSpace: true,
          )),
        ])),
      ));
      await t.pumpAndSettle();
      await tap(find.byTooltip(lang == 'ar' ? 'أدوات الرسم' : 'Drawing tools'));
      await tap(key('drawing-toggle-mobile-rail'));
      final rail = t.getRect(key('drawing-mobile-rail'));
      final scoped = t.getRect(key('pine-witness-rulers'));
      expect(rail.right, closeTo(scoped.left, .01));
      expect(t.takeException(), isNull);
      List<int> pixels(Rect r) =>
          [r.left, r.top, r.right, r.bottom].map((v) => (v*density).round()).toList();
      debugPrintSynchronously(jsonEncode({
        'trace': 'ep40.shell.geometry', 'locale': lang,
        'densityAssumption': density, 'plot': pixels(plot), 'separateRail': pixels(rail),
        'rulers': pixels(all), 'symbolButton': pixels(toolbar), 'navigation': pixels(nav),
        'priceWidthPx': ((all.right - plot.right) * density).round(),
        'timeHeightPx': ((all.bottom - plot.bottom) * density).round(),
        'controlsHeightPx': (toolbar.height * density).round(),
        'navigationGapPx': ((nav.top - toolbar.bottom) * density).round(),
      }));
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
