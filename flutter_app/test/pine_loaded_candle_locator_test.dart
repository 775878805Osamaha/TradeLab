import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _base = 1764583200000;

List<PineChartCandle> _candles() => [
  for (var i = 0; i < 72; i++)
    PineChartCandle(TradeCandle(100.0 + i % 9, 104.0 + i % 9,
      99.0 + i % 9, 101.0 + i % 9, sourceVolume: 12.0),
      _base + (i + (i >= 13 ? 2 : 0)) * 60000,
      _base + (i + (i >= 13 ? 2 : 0) + 1) * 60000,
      confirmed: i < 71),
];

String time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
    .toIso8601String();

void main() {
  test('lookup requires original confirmed source row, rejects gap and future', () {
    final rows = _candles();
    final opens = rows.map((r) => r.openUtcMs).toList();
    final bars = rows.map((r) => r.candle).toList();
    PineChartCandle? findAt(String value) =>
        PineLoadedCandleLocator.lookup(value, opens, rows, bars);
    expect(findAt(time(opens[20])), same(rows[20]));
    expect(findAt(time(opens[20]).substring(0, 16)), same(rows[20]));
    expect(findAt(time(_base + 13 * 60000)), isNull);
    expect(findAt(time(opens.last)), isNull);
    expect(findAt(time(opens.last + 60000)), isNull);
    expect(findAt(time(opens[20] + 1)), isNull);
    expect(findAt('2025-02-31 00:00'), isNull);
    bars[20] = const TradeCandle(110, 112, 109, 111);
    expect(findAt(time(opens[20])), isNull);
  });

  for (final ar in [false, true]) {
    testWidgets('locates an offscreen exact candle at 320dp without changing zoom ar=$ar',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 740);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final rows = _candles();
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: PineWorkspaceChart(
          historicalCandles: rows, lanes: const [],
          navigationWitness: true, drawingWitness: true, fillAvailableSpace: true,
          fullWitnessLabel: 'BINANCE:BTCUSDT · 1m',
        )),
      ));
      await t.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      dynamic cross() => t.widget<CustomPaint>(key('pine-witness-crosshair')).painter;
      final prior = cross();
      final view = prior.viewport;
      final plot = prior.plot as Size;
      expect(view.chartX(index: 20, plotWidth: plot.width, candleCount: rows.length),
        lessThan(0));
      await t.tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      await t.pumpAndSettle();
      await t.tap(key('preview34-locate-loaded-candle'));
      await t.pumpAndSettle();
      final input = key('loaded-candle-utc');
      final apply = key('loaded-candle-locate');
      await t.enterText(input, time(_base + 13 * 60000));
      await t.ensureVisible(apply);
      await t.tap(apply);
      await t.pumpAndSettle();
      expect(key('loaded-candle-not-found'), findsOneWidget);
      expect(cross().viewport, view);
      var exact = time(rows[20].openUtcMs);
      if (ar) {
        exact = exact.replaceAllMapped(RegExp(r'[0-9]'),
          (m) => String.fromCharCode(0x0660 + int.parse(m[0]!)));
      }
      await t.enterText(input, exact);
      await t.tap(apply);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      expect(cross().viewport.barWidth, view.barWidth);
      expect(cross().viewport.chartX(index: 20, plotWidth: plot.width,
        candleCount: rows.length), closeTo(plot.width / 2, 1e-7));
      expect(cross().inspection.value, (index: 20, price: rows[20].candle.close));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('rewind then re-reveal cannot publish a pending UTC location', (t) async {
    final rows = _candles();
    final cursor = ValueNotifier(70);
    addTearDown(cursor.dispose);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ValueListenableBuilder<int>(
      valueListenable: cursor,
      builder: (context, count, child) => PineWorkspaceChart.replay(
        supplied: rows,
        playback: PineReplayPlaybackFrame.fromReply(count, rows.length, {
          'ok': true, 'cursor': count, 'length': rows.length,
          'frame': <String,Object?>{'cursor': count, 'time_close': rows[count - 1].closeUtcMs},
          'drawings': <String,Object?>{},
        }),
        fullWitnessLabel: 'BINANCE:BTCUSDT · 1m',
        fillAvailableSpace: true, navigationWitness: true, drawingWitness: true,
      ),
    ))));
    await t.pumpAndSettle();
    Finder key(String id) => find.byKey(Key(id));
    await t.tap(find.byTooltip('Drawing tools'));
    await t.pumpAndSettle();
    await t.tap(key('preview34-locate-loaded-candle'));
    await t.pumpAndSettle();
    await t.enterText(key('loaded-candle-utc'), time(rows[35].openUtcMs));
    cursor.value = 20;
    await t.pumpAndSettle();
    cursor.value = 70;
    await t.pumpAndSettle();
    await t.tap(key('loaded-candle-locate'));
    await t.pumpAndSettle();
    expect(key('loaded-candle-utc'), findsNothing);
    final dynamic cross = t.widget<CustomPaint>(key('pine-witness-crosshair')).painter;
    expect(cross.inspection.value, isNull);
    expect(cross.viewport.scrollBars, 0);
    expect(t.takeException(), isNull);
  });
}
