import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_heikin_ashi_cache.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_confirmed_fill_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_heikin_ashi.dart';

const _base = 1764583200000;
const _root = Key('ha-dual-source-evidence');
final _bars = [
  const PineChartCandle(
      TradeCandle(100, 105, 98, 104, sourceVolume: 550), _base, _base + 60000),
  const PineChartCandle(TradeCandle(109, 119, 107, 117, sourceVolume: 820),
      _base + 60000, _base + 120000),
  const PineChartCandle(TradeCandle(120, 122, 105, 108, sourceVolume: 1840),
      _base + 120000, _base + 180000),
  const PineChartCandle(TradeCandle(110, 118, 110, 118, sourceVolume: 260),
      _base + 180000, _base + 240000),
];
typedef _Ohlc = (double, double, double, double);

_Ohlc _prices(TradeCandle c) => (c.open, c.high, c.low, c.close);
Iterable<_Ohlc> _baseline(List<TradeCandle> raw) =>
    ChartHeikinAshiCache().valuesFor(raw, Object()).map(_prices);

Future<void> _capture(WidgetTester t, String path) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
  final bytes = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  File(path).writeAsBytesSync(bytes!);
}

void main() {
  test('finite extreme Heikin-Ashi arithmetic cannot poison the next candle', () {
    const max = double.maxFinite;
    const extreme = TradeCandle(max, max, max, max);
    const ordinary = TradeCandle(8, 12, 6, 10);
    final chart = ChartHeikinAshiCache();
    final generation = Object();
    final workspace = PineWorkspaceHeikinAshi();
    for (final project in <List<TradeCandle> Function(List<TradeCandle>)>[
      (raw) => chart.valuesFor(raw, generation), workspace.reveal,
    ]) {
      final earlier = project([extreme]);
      expect(_prices(earlier.single), (max, max, max, max));
      final appended = project([extreme, ordinary]);
      expect(_prices(appended.last), (max, max, 6.0, 9.0));
      expect(earlier, hasLength(1));
      expect(_prices(earlier.single), (max, max, max, max));
    }
  });

  test(
      'verified appends, rewind, live replacement, and prepend never leak synthetic future',
      () {
    final memo = PineWorkspaceHeikinAshi();
    final raw = [
      for (var i = 1; i <= 2000; i++)
        TradeCandle(i + 10.0, i + 12.0, i + 8.0, i + 11.0)
    ];
    final initial = memo.reveal(raw);
    expect(memo.computedBars, 2000);
    expect(initial.map(_prices), _baseline(raw));
    final extended = [...raw, const TradeCandle(2020, 2023, 2020, 2021)];
    final next = memo.reveal(extended);
    expect(memo.computedBars, 1);
    expect(next.map(_prices), _baseline(extended));
    final rewind = memo.reveal(raw.take(200).toList());
    expect(memo.computedBars, 0);
    expect(rewind.length, 200);
    expect(() => rewind[200], throwsRangeError);
    expect(identical(rewind.last, initial[199]), true);
    final replacement = [
      ...raw.take(199),
      const TradeCandle(350, 380, 350, 371)
    ];
    final live = memo.reveal(replacement);
    expect(memo.computedBars, 1);
    expect(live.map(_prices), _baseline(replacement));
    expect(_prices(rewind.last), _prices(initial[199]));
    expect(next.length, 2001);
    expect(_prices(next.last), _baseline(extended).last);

    final prepended = [const TradeCandle(80, 95, 78, 90), ...replacement];
    expect(memo.reveal(prepended).map(_prices), _baseline(prepended));
    expect(memo.computedBars, prepended.length);
  });

  test('bounded memo does not truncate a larger admitted chart', () {
    final input = List<TradeCandle>.generate(
        PineWorkspaceHeikinAshi.maxRetainedBars + 15,
        (i) => TradeCandle(i + 10, i + 13, i + 8, i + 11));
    final memo = PineWorkspaceHeikinAshi();
    expect(memo.reveal(input).length, input.length);
    expect(memo.computedBars, input.length);
    expect(memo.reveal(input.take(2).toList()).length, 2);
    expect(memo.computedBars, 2);
  });

  testWidgets(
      'confirmed Replay rewinds both labels and never reveals the raw future strategy fill',
      (t) async {
    const key = 'raw-price-line';
    Future<void> show(int cursor) async {
      final fill = (
        bar: 2,
        candle: _bars[2],
        price: 120.0,
        kind: PineConfirmedFillKind.buyEntry
      );
      final replay = PineReplayPlaybackFrame.fromReply(cursor, _bars.length, {
        'ok': true,
        'cursor': cursor,
        'length': _bars.length,
        'drawings': <String, Object?>{key: <Object?>[]},
        'frame': <String, Object?>{
          'cursor': cursor,
          'time_close': _bars[cursor - 1].closeUtcMs,
          'scripts': <Object?>[
            [
              key,
              <String, Object?>{
                'bar_index': cursor - 1,
                'confirmed': true,
                'plots': <Object?>[
                  ['Raw close', _bars[cursor - 1].candle.close]
                ],
              },
              null
            ]
          ],
        },
      });
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: PineWorkspaceChart.replay(
        supplied: _bars,
        playback: replay,
        chartKind: ChartKind.heikinAshi,
        confirmedBrokerFills: [fill],
        navigationWitness: true,
        fullWitnessLabel: 'BINANCE:TEST',
      ))));
    }

    await show(3);
    expect(find.text('108.0'), findsOneWidget);
    expect(find.text('113.75'), findsOneWidget);
    final overlay = t
        .widget<CustomPaint>(
            find.byKey(const ValueKey('pine-confirmed-broker-fills')))
        .painter as PineConfirmedFillOverlay;
    expect(overlay.fills.single.price, 120);
    final plot = find.byWidgetPredicate((node) =>
        node is CustomPaint && node.painter is PineWorkspaceCandlePainter);
    final plotRect = t.getRect(plot);
    final candles =
        t.widget<CustomPaint>(plot).painter! as PineWorkspaceCandlePainter;
    Future<void> inspect(int index) async {
      final x = candles.viewport
          .chartX(index: index, candleCount: 3, plotWidth: plotRect.width);
      await t.tapAt(plotRect.topLeft + Offset(x, plotRect.height / 2));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
    }

    final rawPrice =
        find.byKey(const ValueKey('pine-workspace-ha-market-price'));
    final haPrice =
        find.byKey(const ValueKey('pine-workspace-ha-derived-price'));
    await inspect(1);
    expect(t.getRect(plot), plotRect, reason: 'inspection never reflows chart');
    expect(t.widget<Text>(rawPrice).data, '117.0');
    expect(t.widget<Text>(haPrice).data, '113.0');
    expect(
        find.byTooltip(
            'Inspected candle · ${DateTime.fromMillisecondsSinceEpoch(_bars[1].closeUtcMs, isUtc: true).toIso8601String()}\nMarket close · O 109.0 · H 119.0 · L 107.0 · C 117.0'),
        findsOneWidget);
    expect(t.widget<CustomPaint>(plot).painter, same(candles),
        reason: 'inspection repaint is isolated from candle painter');
    expect(
        t
            .widget<CustomPaint>(
                find.byKey(const ValueKey('pine-confirmed-broker-fills')))
            .painter,
        same(overlay));
    final toggle = find.byKey(const ValueKey('pine-workspace-ha-toggle-ohlc'));
    await t.tap(toggle);
    await t.pump();
    final rawOhlc = find.byKey(const ValueKey('pine-workspace-ha-market-ohlc'));
    final haOhlc = find.byKey(const ValueKey('pine-workspace-ha-derived-ohlc'));
    expect(find.descendant(of: rawOhlc, matching: find.text('H 119.0')),
        findsOneWidget);
    expect(find.descendant(of: rawOhlc, matching: find.text('C 117.0')),
        findsOneWidget);
    expect(find.descendant(of: haOhlc, matching: find.text('C ${t.widget<Text>(haPrice).data}')),
        findsOneWidget);
    await t.tap(toggle);
    await t.pump();
    expect(rawOhlc, findsNothing);
    await inspect(2);
    expect(t.widget<Text>(rawPrice).data, '108.0');
    final pane = find.byType(PineViewportGesturePane);
    final priorState = t.state(pane);
    await show(2);
    final widget = t.widget<PineViewportGesturePane>(pane);
    expect(t.state(pane), same(priorState));
    expect(widget.candles.last.close, 117);
    expect(widget.displayScaleCandles!.last.close, 113);
    expect(find.text('117.0'), findsOneWidget);
    expect(find.text('113.0'), findsOneWidget);
    expect(
        t.widgetList<Tooltip>(find.byType(Tooltip)).where((tip) =>
            tip.message?.startsWith('Latest revealed candle') ?? false),
        hasLength(2));
    expect(find.byKey(const ValueKey('pine-confirmed-broker-fills')),
        findsNothing);
    final plotted = t.widget<PineChartOverlay>(find.byType(PineChartOverlay));
    expect(plotted.frame.plots.single.barIndex, 1);
    expect(plotted.frame.plots.single.title, 'Raw close');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'live forming revision updates dual labels without mutating raw OHLCV',
      (t) async {
    Future<void> project(PineChartCandle current) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: PineWorkspaceChart(
        lanes: const [],
        historicalCandles: [_bars.first, current],
        chartKind: ChartKind.heikinAshi,
        navigationWitness: true,
        fullWitnessLabel: 'BINANCE:TEST',
        confirmedLiveIntervalMs: 60000,
      ))));
    }

    const partial = PineChartCandle(
        TradeCandle(109, 111, 107, 110, sourceVolume: 36),
        _base + 60000,
        _base + 120000,
        confirmed: false);
    await project(partial);
    expect(find.text('Market last'), findsOneWidget);
    expect(find.text('110.0'), findsOneWidget);
    expect(find.text('109.25'), findsOneWidget);
    final pane = find.byType(PineViewportGesturePane);
    final before = t.widget<PineViewportGesturePane>(pane);
    expect(before.candles.last, same(partial.candle));
    expect(before.witnessStyle!.chrome!.revealedVolumes, [550, 36]);
    await project(_bars[1]);
    expect(find.text('Market close'), findsOneWidget);
    expect(find.text('117.0'), findsOneWidget);
    expect(find.text('113.0'), findsOneWidget);
    final after = t.widget<PineViewportGesturePane>(pane);
    expect(after.candles.last, same(_bars[1].candle));
    expect(after.witnessStyle!.chrome!.revealedVolumes, [550, 820]);
    expect(before.displayScaleCandles!.last.close, 109.25);
    expect(t.takeException(), isNull);
  });

  final public = Platform.environment['TRADELAB_COMPARE_PUBLIC_15M_RECEIPT'];
  testWidgets('inspect an earlier closed Binance BTCUSDT bar on Linux',
      (t) async {
    final evidence = Platform.environment['TRADELAB_HA_INSPECTION_EVIDENCE'];
    if (evidence != null) {
      final bytes = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final family in ['HaInspection', 'sans-serif']) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    final archive = jsonDecode(File(public!).readAsStringSync()) as Map;
    expect(archive['provider'], 'Binance Spot');
    expect(archive['interval'], '15m');
    final rows = (archive['series'] as Map)['BTCUSDT'] as List;
    expect(rows, hasLength(80));
    final source = [
      for (final row in rows.cast<List>())
        PineChartCandle(
            TradeCandle(
                double.parse(row[2] as String),
                double.parse(row[3] as String),
                double.parse(row[4] as String),
                double.parse(row[5] as String),
                sourceVolume: double.parse(row[6] as String)),
            row[0] as int,
            row[1] as int),
    ];
    t.view.physicalSize = const Size(390, 620);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(RepaintBoundary(
      key: _root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: evidence == null ? null : 'HaInspection'),
        home: Scaffold(
          body: PineWorkspaceChart(
            lanes: const [],
            historicalCandles: source,
            chartKind: ChartKind.heikinAshi,
            navigationWitness: true,
            fullWitnessLabel: 'BINANCE:BTCUSDT · 15m',
            fillAvailableSpace: true,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final plot = find.byWidgetPredicate((node) =>
        node is CustomPaint && node.painter is PineWorkspaceCandlePainter);
    final rect = t.getRect(plot);
    final painter =
        t.widget<CustomPaint>(plot).painter! as PineWorkspaceCandlePainter;
    final index = source.length - 7;
    final bar = source[index].candle;
    final x = painter.viewport.chartX(
        index: index, candleCount: source.length, plotWidth: rect.width);
    expect(x, greaterThan(0));
    await t.tapAt(rect.topLeft + Offset(x, rect.height * .48));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    final raw = find.byKey(const ValueKey('pine-workspace-ha-market-price'));
    final ha = find.byKey(const ValueKey('pine-workspace-ha-derived-price'));
    expect(t.widget<Text>(raw).data, bar.close.toString());
    // Reference publishes (O+H+L+C)/4. Check independently with a
    // tolerance for only the boundary conversion of real binary floats.
    expect(double.parse(t.widget<Text>(ha).data!),
        closeTo((bar.open + bar.high + bar.low + bar.close) / 4, 1e-9));
    expect(t.getRect(plot), rect);
    final toggle = find.byKey(const ValueKey('pine-workspace-ha-toggle-ohlc'));
    await t.tap(toggle);
    await t.pumpAndSettle();
    final original = find.byKey(const ValueKey('pine-workspace-ha-market-ohlc'));
    final synthetic = find.byKey(const ValueKey('pine-workspace-ha-derived-ohlc'));
    for (final (label, value) in [('O', bar.open), ('H', bar.high), ('L', bar.low), ('C', bar.close)]) {
      expect(find.descendant(of: original, matching: find.text('$label $value')),
          findsOneWidget);
    }
    final projectedClose = find.descendant(of: synthetic, matching: find.textContaining('C '));
    expect(double.parse(t.widget<Text>(projectedClose).data!.substring(2)),
        closeTo((bar.open + bar.high + bar.low + bar.close) / 4, 1e-9));
    expect(t.widget<Text>(raw).data, bar.close.toString());
    if (evidence != null) await _capture(t, evidence);
    expect(t.takeException(), isNull);
  }, skip: public == null);

  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES'
  ].every(env.containsKey);
  testWidgets(
      'configured native strategy reads raw close and fills the raw market open while HA changes display only',
      (t) async {
    t.view.physicalSize = const Size(390, 690);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final evidence = env['TRADELAB_HA_EVIDENCE_DIR'];
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final font in ['HaEvidence', 'sans-serif']) {
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final nativeBars = [
      for (var i = 0; i < 20; i++)
        PineChartCandle(
          TradeCandle(100.0 + i * .55, 104.0 + i * .55, 98.0 + i * .55,
              101.0 + i * .55 + ((i % 4) - 1) * 1.5,
              sourceVolume: 210.0 + (i % 6) * 43),
          _base + i * 60000,
          _base + (i + 1) * 60000,
        ),
      for (final row in _bars)
        PineChartCandle(row.candle, row.openUtcMs + 20 * 60000,
            row.closeUtcMs + 20 * 60000),
    ];
    final strategy = PineWorkspaceScript(
        id: 'raw-ha-witness',
        title: 'Raw execution witness',
        kind: PineLaneKind.strategy,
        inputs: const {'Offset': 3.0},
        source: '''
//@version=6
strategy("Raw execution witness", overlay=true)
b = input.float(1.0, "Offset")
plot(close + b, "Market close plus configured offset")
if bar_index == 20
    strategy.entry("L", strategy.long, qty=1)
''');
    final lanes = (await t.runAsync(() async {
      final runtime = await PineRuntimeService.start(
          bridgePath: env['TRADELAB_PINE_BRIDGE']!,
          pythonHome: env['TRADELAB_PY_HOME']!,
          modulesPath: env['TRADELAB_PINE_MODULES']!);
      final manager = PineWorkspaceManager(runtime);
      try {
        final data = await manager.evaluate(
            workspace: PineWorkspaceSnapshot([strategy]),
            symbol: 'BINANCE:TEST',
            timeframe: '1',
            candles: nativeBars);
        expect(data.single.error, isNull);
        return data;
      } finally {
        manager.close();
        await runtime.close();
      }
    }))!;

    Future<PineChartOverlay> draw(ChartKind kind) async {
      await t.pumpWidget(RepaintBoundary(
          key: _root,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme:
                ThemeData(fontFamily: evidence == null ? null : 'HaEvidence'),
            home: Scaffold(
                body: PineWorkspaceChart(
              lanes: lanes,
              chartKind: kind,
              navigationWitness: true,
              fillAvailableSpace: true,
              fullWitnessLabel: 'BINANCE:TEST · 1m',
            )),
          )));
      await t.pumpAndSettle();
      return t.widget<PineChartOverlay>(find.byType(PineChartOverlay));
    }

    final candles = await draw(ChartKind.candles);
    final first = candles.frame.fills.single;
    expect(first.barIndex, 21);
    expect(double.parse(first.price), _bars[1].candle.open);
    final state = t.state(find.byType(PineViewportGesturePane));
    if (evidence != null)
      await _capture(t, '$evidence/TradeLab-Raw-Execution-Linux.png');

    final ha = await draw(ChartKind.heikinAshi);
    expect(t.state(find.byType(PineViewportGesturePane)), same(state));
    expect(double.parse(ha.frame.fills.single.price), _bars[1].candle.open);
    expect(ha.frame.fills.single.barIndex, first.barIndex);
    expect(ha.frame.plots.map((p) => p.title),
        everyElement('Market close plus configured offset'));
    final pane =
        t.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane));
    expect(pane.candles.map((c) => c.close),
        nativeBars.map((row) => row.candle.close));
    expect(pane.displayScaleCandles!.last.close, 114);
    expect(find.text('118.0'), findsOneWidget);
    expect(find.text('114.0'), findsOneWidget);
    final painter = t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<PineWorkspaceCandlePainter>()
        .single;
    expect(ha.frame.plots.last.y, closeTo(painter.scale.y(121), 1e-8));
    expect(ha.frame.plots.last.y, isNot(closeTo(painter.scale.y(117), 1e-8)));
    expect(ha.frame.fills.single.y,
        closeTo(painter.scale.y(nativeBars[21].candle.open), 1e-8));
    final projected =
        lanes.single.run!.result.events.map((e) => (e['tick'] as Map)['plots']);
    expect(projected.map((p) => (p as List).single[1]),
        nativeBars.map((row) => row.candle.close + 3));
    expect(t.takeException(), isNull);
    if (evidence != null)
      await _capture(t, '$evidence/TradeLab-HA-Raw-Execution-Linux.png');
  }, skip: !hasNative);
}
