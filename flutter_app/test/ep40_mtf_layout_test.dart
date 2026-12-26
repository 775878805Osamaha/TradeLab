import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_mtf_layout.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

final _start = DateTime.utc(2025, 2).millisecondsSinceEpoch;
List<PineChartCandle> _rows(int minutes, int count) => [
  for (var i = 0; i < count; i++)
    PineChartCandle(
      TradeCandle(100.0 + i, 102.0 + i, 98.0 + i, 101.0 + i,
          sourceVolume: 1.0 + i),
      _start + i * minutes * 60000, _start + (i + 1) * minutes * 60000,
    ),
];

void main() {
  test('closed 3m to 15m aggregation is invariant under suffix extension', () {
    final rows = _rows(3, 101);
    final full = ep40AggregateCloses(rows, 3, 15);
    expect(full, hasLength(20));
    final first = full.first;
    expect((first.openUtcMs, first.closeUtcMs), (_start, _start + 900000));
    final c = first.candle;
    expect((c.open, c.high, c.low, c.close, c.sourceVolume),
        (100.0, 106.0, 98.0, 105.0, 15.0));
    for (var i = 0; i <= rows.length; i++) {
      final prefix = ep40AggregateCloses(rows.take(i).toList(), 3, 15);
      expect(prefix.map((x) => x.toPineBar().wire()).toList(),
          full.take(i ~/ 5).map((x) => x.toPineBar().wire()).toList());
    }
    final cut = ep40AggregateCloses(rows.skip(1).toList(), 3, 15);
    expect(cut, hasLength(19));
    expect(cut.first.openUtcMs, _start + 900000);
  });

  test('no partial, missing or duplicated base candle may silently pass', () {
    final rows = _rows(3, 18);
    for (final broken in [
      [...rows]..removeAt(3),
      [...rows]..insert(4, rows[3]),
      [...rows]..[3] = PineChartCandle(rows[3].candle, rows[3].openUtcMs,
          rows[3].closeUtcMs, confirmed: false),
      [...rows]..[3] = PineChartCandle(const TradeCandle(10, 12, 8, 11),
          rows[3].openUtcMs, rows[3].closeUtcMs),
    ]) {
      expect(() => ep40AggregateCloses(broken, 3, 15), throwsFormatException);
    }
    expect(() => ep40AggregateCloses(rows, 3, 5), throwsFormatException);
    expect(() => ep40AggregateCloses(_rows(3, 257), 3, 15), throwsFormatException);
  });

  test('cursor centers agree at exact UTC closes for every supported split', () {
    for (final (minutes, targets) in [
      (1, [3, 5, 15]), (3, [15, 30, 60]), (5, [15, 30, 60]), (15, [30, 60, 120]),
    ]) {
      for (final higher in targets) {
        final series = Ep40MtfSeries.from(_rows(minutes, 200).skip(1).toList(),
            minutes, higher)!;
        final a = series.viewport(false, 341, 2.3, 71.8);
        final b = series.viewport(true, 341, 2.3, 71.8);
        for (var i = 0; i < series.base.length; i++) {
          final index = series.upperIndex(i);
          if ((i + 1) % series.ratio != 0) {
            expect(index, isNull);
            continue;
          }
          expect(series.base[i].closeUtcMs, series.upper[index!].closeUtcMs);
          final x = a.chartX(index: i, candleCount: series.base.length, plotWidth: 341);
          final y = b.chartX(index: index, candleCount: series.upper.length, plotWidth: 341);
          expect(x, closeTo(y, 1e-9));
        }
      }
    }
  });

  for (final ar in [false, true]) {
    testWidgets('linked ranges preserve exact closes, expose off-screen cursor, ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await t.binding.setSurfaceSize(const Size(366, 760));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final retired = Completer<void>();
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(Brightness.light),
        home: Ep40MtfLayout(
          symbol: tradeSymbols.firstWhere((s) => s.code == 'BTCUSDT'),
          interval: '5m',
          fixture: PreviewFixture('Test', 'BINANCE:BTCUSDT', '5', _rows(5, 123),
              const [], null),
          current: () => true,
          retired: retired.future,
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        await t.tap(key(id));
        await t.pumpAndSettle();
      }
      Future<void> range(String id) async {
        await tap('mtf-navigation');
        await tap(id);
      }
      String close() => t.widget<Text>(key('mtf-close')).data!;
      double spacing(String panel) {
        final paint = find.descendant(of: key('mtf-$panel-chart'),
          matching: find.byWidgetPredicate((w) =>
              w is CustomPaint && w.painter is PineWorkspaceCandlePainter));
        final painter = t.widget<CustomPaint>(paint).painter! as PineWorkspaceCandlePainter;
        return painter.viewport.barWidth;
      }

      expect(close(), endsWith('10:15 UTC'));
      await tap('mtf-frame-30');
      expect(close(), endsWith('10:00 UTC'));
      expect(find.textContaining(ar ? 'خارج الفترة المشتركة' : 'outside the shared window'),
        findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      await tap('mtf-frame-15');
      expect(close(), endsWith('10:00 UTC'));
      await tap('mtf-higher-chart');
      final selected = close();
      expect(selected, isNot(endsWith('10:00 UTC')));
      await tap('mtf-frame-30');
      expect(close(), selected);
      final initial = spacing('base');
      await t.drag(key('mtf-base-chart'), const Offset(300, 0));
      await t.pumpAndSettle();
      expect(key('mtf-base-cursor'), findsNothing);
      expect(find.textContaining(ar ? 'خارج العرض' : 'Selection off screen'), findsNWidgets(2));
      await range('mtf-center');
      expect(key('mtf-base-cursor'), findsOneWidget);
      expect(close(), selected);
      expect(spacing('base'), closeTo(initial, 1e-9));
      await range('mtf-fit-all');
      expect(close(), selected);
      final fit = spacing('base');
      expect(fit, lessThan(initial));
      expect(spacing('higher'), closeTo(6 * fit, 1e-9));
      await range('mtf-latest');
      expect(close(), endsWith('10:00 UTC'));
      expect(key('mtf-higher-cursor'), findsOneWidget);
      expect(spacing('base'), closeTo(fit, 1e-9));
      expect(t.takeException(), isNull);
    });

    testWidgets('workspace opens two linked panes and restores choices, ar=$ar', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 850);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        final item = key(id);
        expect(item, findsOneWidget);
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }
      var calls = 0;
      Future<void> mount() async {
        await t.pumpWidget(MaterialApp(
          locale: Locale(ar ? 'ar' : 'en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light),
          home: Scaffold(body: Preview34ChartScreen(
            symbols: symbols, active: true, onAccount: () {}, onImmersive: (_) {},
            loadMarket: (symbol, interval) async {
              calls++;
              return PreviewFixture('Test', 'BINANCE:${symbol.code}', '5',
                  _rows(5, 120), const [], null);
            },
          )),
        ));
        await t.pumpAndSettle();
        await tap('preview34-chart-more');
        await tap('chart-workspace');
        await tap('workspace-mtf');
      }

      await mount();
      expect(key('mtf-base-cursor'), findsOneWidget);
      expect(key('mtf-higher-cursor'), findsOneWidget);
      expect(t.getCenter(key('mtf-base-cursor')).dx,
          closeTo(t.getCenter(key('mtf-higher-cursor')).dx, .01));
      PineWorkspaceCandlePainter painter(String id) {
        final paint = find.descendant(of: key(id), matching: find.byWidgetPredicate((w) =>
            w is CustomPaint && w.painter is PineWorkspaceCandlePainter));
        return t.widget<CustomPaint>(paint).painter! as PineWorkspaceCandlePainter;
      }
      final initialBase = painter('mtf-base-chart');
      final initialUpper = painter('mtf-higher-chart');
      await tap('mtf-previous');
      expect(key('mtf-higher-cursor'), findsNothing);
      expect(find.textContaining(ar ? 'لا إغلاق متزامن' : 'No matching close'), findsOneWidget);
      // A cursor-only change should not recompute either price domain or
      // invalidate the candle layers when the upper readout becomes empty.
      expect(painter('mtf-base-chart').shouldRepaint(initialBase), isFalse);
      expect(painter('mtf-higher-chart').shouldRepaint(initialUpper), isFalse);
      await tap('mtf-higher-chart');
      expect(key('mtf-base-cursor'), findsOneWidget);
      expect(key('mtf-higher-cursor'), findsOneWidget);
      final before = painter('mtf-base-chart').viewport.scrollBars;
      await t.drag(key('mtf-higher-chart'), const Offset(90, 0));
      await t.pumpAndSettle();
      expect(painter('mtf-base-chart').viewport.scrollBars, greaterThan(before));
      expect(painter('mtf-base-chart').shouldRepaint(initialBase), isTrue);
      Future<void> spread(Offset direction) async {
        final center = t.getCenter(key('mtf-base-chart'));
        final a = await t.startGesture(center - direction * 32, pointer: 21);
        final b = await t.startGesture(center + direction * 32, pointer: 22);
        for (final delta in [18.0, 16.0, 8.0]) {
          await a.moveBy(direction * -delta);
          await b.moveBy(direction * delta);
          await t.pump();
        }
        await b.up();
        await a.up();
        await t.pumpAndSettle();
      }
      final lower = painter('mtf-base-chart').viewport;
      final upper = painter('mtf-higher-chart').viewport;
      await spread(const Offset(0, 1));
      expect(painter('mtf-base-chart').viewport, lower);
      expect(painter('mtf-higher-chart').viewport, upper);
      await spread(const Offset(1, 0));
      final lowerZoom = painter('mtf-base-chart').viewport.barWidth / lower.barWidth;
      final upperZoom = painter('mtf-higher-chart').viewport.barWidth / upper.barWidth;
      expect(lowerZoom, greaterThan(1));
      expect(lowerZoom, closeTo(upperZoom, 1e-9));
      await tap('mtf-frame-30');
      await tap('mtf-toggle');
      final split = painter('mtf-higher-chart');
      await tap('mtf-previous');
      expect(painter('mtf-higher-chart').shouldRepaint(split), isFalse);
      await tap('mtf-save');
      expect(calls, 1, reason: 'No second network subscription or shadow chart fetch');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await mount();
      expect(calls, 2);
      expect(t.widget<Flex>(key('mtf-split')).direction, Axis.horizontal);
      expect(t.widget<PreviewAction>(key('mtf-frame-30')).selected, isTrue);
      expect(t.takeException(), isNull);
    });
  }
}
