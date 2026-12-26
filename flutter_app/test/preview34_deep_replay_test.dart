import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_replay.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const step = 300000;
const btc = TradeSymbol(
  'BTCUSDT',
  'Bitcoin',
  InstrumentKind.crypto,
  TradeSource.binance,
);
final now = DateTime.utc(2026, 12, 13, 13, 42);
final stop = DateTime.utc(2026, 12, 13, 13, 40).millisecondsSinceEpoch;

PineChartCandle bar(int closed) => PineChartCandle(
      const TradeCandle(100, 103, 99, 102, sourceVolume: 8),
      closed - step,
      closed,
    );

List<Object> rawBar(int opened) => [
      opened,
      '100',
      '103',
      '99',
      '102',
      '8',
      opened + step - 1,
      '800',
      1,
      '1',
      '100',
      '0',
    ];

final class Driver implements Preview34DeepReplayDriver {
  final requests = <(int, Completer<List<PineChartCandle>>)>[];
  int cancels = 0, closed = 0;
  @override
  int get durationMs => step;
  @override
  String get interval => '5m';
  @override
  int get sealedThroughMs => stop;
  @override
  String get seriesIdentity => 'BINANCE:BTCUSDT · 5m';
  @override
  Future<List<PineChartCandle>> read(int closeUtcMs) {
    final completion = Completer<List<PineChartCandle>>();
    requests.add((closeUtcMs, completion));
    return completion.future;
  }

  @override
  void cancel() => cancels++;
  @override
  void close() => closed++;
}

final class StrategyDriver extends Driver
    implements Preview34VerifiedStrategyReplayDriver, Preview34CheckpointConfirmationDriver,
        Preview34CheckpointReopenDriver, Preview34CheckpointComparisonDriver {
  @override
  bool canReopenCheckpoint = false;
  @override
  bool canCompareCheckpoint = false;
  final comparisons = <int>[];
  int checkpointDistance = step;
  @override
  Future<Preview34ReplayEquityComparison> compareCheckpoint(int displayedCloseUtcMs) async {
    comparisons.add(displayedCloseUtcMs);
    return (
      checkpoint: (closeUtcMs: displayedCloseUtcMs-checkpointDistance, equity: '100.125'),
      displayed: (closeUtcMs: displayedCloseUtcMs, equity: '102.750'),
    );
  }
  final reopenings = <int>[];
  @override
  Future<List<PineChartCandle>> reopenLatestCheckpoint(int ceilingCloseUtcMs) {
    reopenings.add(ceilingCloseUtcMs);
    return read(ceilingCloseUtcMs);
  }
  @override
  bool canConfirmCheckpoint = true;
  final persistence = <bool>[];
  @override
  String get strategyTitle => 'Local strategy';
  @override
  ({int cursor, int? anchor, bool checkpointSaved, String equity})? outcome;
  @override
  Future<List<PineChartCandle>> readVerified(int closeUtcMs,
      {required bool persist}) {
    persistence.add(persist);
    return read(closeUtcMs);
  }
}

final class _BoundedStrategy extends StrategyDriver implements Preview34BoundedDeepReplayDriver {
  @override
  int get firstOpenUtcMs => stop - 3 * step;
}

final class BoundedDriver extends Driver implements Preview34BoundedDeepReplayDriver {
  @override
  int get firstOpenUtcMs => stop - 8 * step;
}

void main() {
  Widget report(BoundedDriver driver, int close) => MaterialApp(
    home: Scaffold(body: Preview34DeepReplayPane(
      driver: driver, initialCloseUtcMs: close, onExit: () {},
    )),
  );
  int displayed(WidgetTester tester) => tester
      .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
      .historicalCandles.last.closeUtcMs;

  testWidgets('same driver rewind drains once and admits only the latest close',
      (tester) async {
    final driver = BoundedDriver();
    await tester.pumpWidget(report(driver, stop));
    await tester.pumpAndSettle();
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(displayed(tester), stop);
    await tester.pumpWidget(report(driver, stop - step));
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(driver.requests.last.$1, stop - step);
    await tester.pumpWidget(report(driver, stop - 2 * step));
    await tester.pumpWidget(report(driver, stop - 3 * step));
    expect(driver.requests, hasLength(2));
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(driver.requests.map((r) => r.$1), [stop, stop - step, stop - 3 * step]);
    driver.requests.last.$2.complete([bar(stop - 3 * step)]);
    await tester.pumpAndSettle();
    expect(displayed(tester), stop - 3 * step);
    expect(driver.closed, 0);
    await tester.pumpWidget(report(driver, stop + step));
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(driver.requests, hasLength(3));
  });

  testWidgets('retired series cannot overwrite a newer series completing first',
      (tester) async {
    final old = BoundedDriver();
    final current = BoundedDriver();
    await tester.pumpWidget(report(old, stop));
    await tester.pumpAndSettle();
    await tester.pumpWidget(report(current, stop - step));
    await tester.pumpAndSettle();
    expect(old.closed, 1);
    current.requests.single.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    old.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(displayed(tester), stop - step);
    expect(current.closed, 0);
  });

  testWidgets('resume cannot publish an outstanding manual step',
      (tester) async {
    final driver = BoundedDriver();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(report(driver, stop - step));
    await tester.pumpAndSettle();
    driver.requests.single.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    final next = find.byKey(const Key('preview34-deep-replay-next'));
    await tester.tap(next);
    await tester.pump();
    expect(driver.requests.last.$1, stop);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(displayed(tester), stop - step);
    expect(driver.requests, hasLength(2));
    await tester.tap(next);
    await tester.pump();
    expect(driver.requests, hasLength(3));
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(displayed(tester), stop);
  });

  testWidgets('report Replay selects one exact close and rejects future frames',
      (tester) async {
    final driver = BoundedDriver();
    final target = stop - 2 * step;
    Widget app(int close) => MaterialApp(home: Scaffold(body:
      Preview34DeepReplayPane(
        key: ValueKey(close), driver: driver, initialCloseUtcMs: close,
        onExit: () {},
      )));
    await tester.pumpWidget(app(stop + step));
    await tester.pumpAndSettle();
    expect(driver.requests, isEmpty);
    await tester.pumpWidget(app(target));
    await tester.pumpAndSettle();
    expect(driver.requests.single.$1, target);
    driver.requests.single.$2.complete([bar(target), bar(target + step)]);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    final retry = find.byKey(const Key('preview34-deep-replay-retry'));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(driver.requests.last.$1, target);
    driver.requests.last.$2.complete([bar(target)]);
    await tester.pumpAndSettle();
    expect(tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
        .historicalCandles.single.closeUtcMs, target);
  });
  testWidgets('verified equity comparison leaves the visible Replay cursor unchanged',
      (tester) async {
    final driver = StrategyDriver()..canCompareCheckpoint = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    final compare = by('preview34-strategy-replay-compare');
    expect(compare, findsNothing);
    await tester.tap(by('preview34-deep-replay-date'));
    await tester.pumpAndSettle();
    await tester.enterText(by('preview34-history-date-input'), '2026-12-13 13:35');
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-history-date-submit'));
    await tester.pumpAndSettle();
    driver.outcome = (cursor: 3, anchor: null, checkpointSaved: false, equity: '102.750');
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    await tester.tap(compare);
    await tester.pumpAndSettle();
    expect(driver.comparisons, [stop]);
    expect(driver.requests, hasLength(1));
    final result = tester.widget<PreviewRow>(by('preview34-replay-equity-comparison'));
    expect(result.title, contains('100.125'));
    expect(tester.widget<PreviewRow>(by('preview34-replay-equity-comparison-displayed')).title,
        contains('102.750'));
    expect(tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
        .historicalCandles.single.closeUtcMs, stop);
  });


  testWidgets('comparison rejects a partial candle and pre-archive close without moving Replay',
      (tester) async {
    final driver = _BoundedStrategy()..canCompareCheckpoint = true;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34DeepReplayPane(
        driver: driver, initialCloseUtcMs: stop, onExit: () {}))));
    await tester.pump();
    driver.outcome = (cursor: 3, anchor: null, checkpointSaved: false, equity: '102.750');
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    final compare = find.byKey(const Key('preview34-strategy-replay-compare'));
    final result = find.byKey(const Key('preview34-replay-equity-comparison'));
    for (final distance in [step - 1, 3 * step, 2 * step]) {
      driver.checkpointDistance = distance;
      await tester.ensureVisible(compare);
      await tester.tap(compare);
      await tester.pumpAndSettle();
      expect(result, distance == 2 * step ? findsOneWidget : findsNothing);
      expect(displayed(tester), stop);
      expect(driver.requests, hasLength(1));
    }
    expect(driver.comparisons, [stop, stop, stop]);
  });

  testWidgets('date reopen uses an earlier exact ceiling without an ordinary seek',
      (tester) async {
    final driver = StrategyDriver()..canReopenCheckpoint = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    await tester.tap(by('preview34-deep-replay-date'));
    await tester.pumpAndSettle();
    final input = by('preview34-history-date-input');
    final submit = by('preview34-history-date-submit');
    await tester.enterText(input, '2026-12-13 13:35');
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    driver.outcome = (cursor: 3, anchor: null, checkpointSaved: false, equity: '100.50');
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-strategy-replay-reopen-date'));
    await tester.pumpAndSettle();
    expect(driver.reopenings, isEmpty);
    await tester.enterText(input, '2026-12-13 13:31');
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewRow>(submit).onTap, isNull);
    await tester.enterText(input, '2026-12-13 13:30');
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewRow>(submit).subtitle,
        'Close: 2026-12-13 13:35 UTC');
    expect(driver.reopenings, isEmpty);
    await tester.tap(submit);
    await tester.pump();
    expect(driver.reopenings, [stop - step]);
    expect(driver.persistence, [false]);
    driver.outcome = (cursor: 2, anchor: 2, checkpointSaved: true, equity: '100.20');
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
        .historicalCandles.single.closeUtcMs, stop - step);
  });


  for (final reopen in [false, true]) {
    testWidgets('background retires protected checkpoint action (reopen=$reopen)',
        (tester) async {
      final driver = StrategyDriver()..canReopenCheckpoint = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
      ));
      Finder by(String value) => find.byKey(ValueKey(value));
      await tester.tap(by('preview34-deep-replay-date'));
      await tester.pumpAndSettle();
      await tester.enterText(by('preview34-history-date-input'), '2026-12-13 13:35');
      await tester.pumpAndSettle();
      await tester.tap(by('preview34-history-date-submit'));
      await tester.pumpAndSettle();
      driver.outcome = (cursor: 3, anchor: null, checkpointSaved: false, equity: '100.50');
      driver.requests.single.$2.complete([bar(stop)]);
      await tester.pumpAndSettle();
      await tester.tap(by(reopen ? 'preview34-strategy-replay-reopen'
          : 'preview34-strategy-replay-save'));
      await tester.pump();
      final cancellations = driver.cancels;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(driver.cancels, cancellations + 1);
      driver.outcome = (cursor: 2, anchor: 2, checkpointSaved: true, equity: '99.00');
      driver.requests.last.$2.complete([bar(reopen ? stop - step : stop)]);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(driver.requests, hasLength(2));
      final chart = tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
      expect(chart.historicalCandles.single.closeUtcMs, stop);
      expect(find.text('100.50'), findsOneWidget);
      expect(find.text('99.00'), findsNothing);
    });
  }

  testWidgets('reopen is explicit and retains the previous frame when no point verifies', (tester) async {
    final driver = StrategyDriver()..canReopenCheckpoint = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    final reopen = by('preview34-strategy-replay-reopen');
    expect(reopen, findsNothing);
    await tester.tap(by('preview34-deep-replay-date'));
    await tester.pumpAndSettle();
    await tester.enterText(by('preview34-history-date-input'), '2026-12-13 13:35');
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-history-date-submit'));
    await tester.pumpAndSettle();
    driver.outcome = (cursor: 3, anchor: null, checkpointSaved: false, equity: '100.50');
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(driver.reopenings, isEmpty);
    await tester.tap(reopen);
    await tester.pump();
    expect(driver.reopenings, [stop]);
    driver.requests.last.$2.completeError(StateError('no verified point'));
    await tester.pumpAndSettle();
    expect(find.text('No verified checkpoint reopened'), findsOneWidget);
    expect(driver.persistence, [false]); // no silent seek fallback
  });


  test('public transport always pins the real close, even at newest cutoff',
      () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      final end = int.parse(request.url.queryParameters['endTime']!);
      return http.Response(jsonEncode([rawBar(end + 1 - step)]), 200,
          headers: {'date': HttpDate.format(now)});
    });
    final driver = Preview34BinanceDeepReplayDriver(
      symbol: btc,
      interval: '5m',
      api: Preview34ClosedCandles(client: client, clock: () => now),
      admittedAt: now,
    );
    addTearDown(driver.close);
    expect((await driver.read(stop)).single.closeUtcMs, stop);
    expect((await driver.read(stop - step)).single.closeUtcMs, stop - step);
    await expectLater(driver.read(stop + step), throwsFormatException);
    expect(requested.map((uri) => uri.host), everyElement('data-api.binance.vision'));
    expect(requested.map((uri) => uri.queryParameters['endTime']), [
      '${stop - 1}',
      '${stop - step - 1}',
    ]);
    expect(requested.map((uri) => uri.queryParameters['limit']),
        everyElement('128'));
  });

  test('invalid observations cannot widen the causal chart prefix', () {
    const bad = <int>[-1, 0, 4];
    for (final mode in bad) {
      expect(
          () => verifyPreview34DeepReplayPage(
                [bar(stop - step * mode), bar(stop)],
                closeUtcMs: stop,
                durationMs: step,
                sealedThroughMs: stop,
              ),
          throwsFormatException,
          reason: '$mode');
    }
    expect(
        () => verifyPreview34DeepReplayPage(
              List.generate(129, (i) => bar(stop - (128 - i) * step)),
              closeUtcMs: stop,
              durationMs: step,
              sealedThroughMs: stop,
            ),
        throwsFormatException);
  });

  testWidgets('chart entry seeks by date, fences rewind and retires the driver',
      (tester) async {
    final driver = Driver();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final source = PreviewFixture(
      'Verified mock Binance',
      'BINANCE:BTCUSDT',
      '5',
      [bar(stop - step), bar(stop)],
      const [],
      null,
    );
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (_, __) async => source,
      loadOlderMarket: (_, __, ___) async => source,
      openDeepReplay: (_, __) => driver,
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-chart-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-deep-replay-option')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-deep-replay-date')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('preview34-history-date-input')),
      '2026-12-13 13:35',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview34-history-date-submit')));
    await tester.pumpAndSettle();
    expect(driver.requests.single.$1, stop);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('preview34-deep-replay-close')))
          .data,
      'No verified position',
    );
    driver.requests.single.$2.complete([bar(stop - step), bar(stop)]);
    await tester.pumpAndSettle();
    final shown =
        tester.widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart));
    expect(shown.historicalCandles.last.closeUtcMs, stop);
    expect(shown.lanes, isEmpty);
    final chartElement = tester.element(find.byType(PineWorkspaceChart));
    await tester.tap(find.byKey(const Key('preview34-deep-replay-back')));
    await tester.pump();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(driver.requests.last.$1, stop - step);
    final cancel = find.byKey(const Key('preview34-deep-replay-cancel'));
    final cancelAction = tester.widget<PreviewAction>(cancel).onPressed!;
    cancelAction();
    cancelAction(); // duplicate delivery before rebuild is harmless
    await tester.pump();
    final retry = find.byKey(const Key('preview34-deep-replay-retry'));
    expect(tester.widget<PreviewAction>(retry).onPressed, isNull);
    expect(find.text('Waiting for Replay to stop…'), findsOneWidget);
    expect(driver.requests, hasLength(2));
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.tap(retry);
    await tester.pump();
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(PineWorkspaceChart)), same(chartElement));
    expect(
        tester
            .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
            .historicalCandles
            .last
            .closeUtcMs,
        stop - step);
    await tester.tap(find.byKey(const Key('preview34-deep-replay-exit')));
    await tester.pumpAndSettle();
    expect(driver.closed, 1);
  });

  testWidgets('forward step keeps its old frame; background pauses playback',
      (tester) async {
    final driver = Driver();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    Future<void> tap(String value) => tester.tap(by(value));
    await tap('preview34-deep-replay-date');
    await tester.pumpAndSettle();
    await tester.enterText(
        by('preview34-history-date-input'), '2026-12-13 13:20');
    await tester.pumpAndSettle();
    await tap('preview34-history-date-submit');
    await tester.pumpAndSettle();

    final first = stop - 3 * step;
    int shown() => tester
        .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
        .historicalCandles
        .last
        .closeUtcMs;
    driver.requests.single.$2.complete([bar(first)]);
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(PineWorkspaceChart));
    final time = tester.widget<Text>(by('preview34-deep-replay-close')).data;
    final status = by('preview34-deep-replay-transport-status');
    expect(tester.widget<Text>(status).data, 'Paused');
    await tap('preview34-deep-replay-next');
    await tester.pump();
    expect(driver.requests.last.$1, first + step);
    expect(tester.widget<Text>(status).data, 'Verifying Replay position…');
    expect(shown(), first);
    expect(tester.getRect(find.byType(PineWorkspaceChart)), rect);
    expect(tester.widget<Text>(by('preview34-deep-replay-close')).data, time);
    driver.requests.last.$2.complete([bar(first + step)]);
    await tester.pumpAndSettle();
    expect(shown(), first + step);
    expect(tester.widget<Text>(status).data, 'Paused');

    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(seconds: 1));
    expect(driver.requests.last.$1, first + 2 * step);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    driver.requests.last.$2.complete([bar(first + 2 * step)]);
    await tester.pump(const Duration(seconds: 5));
    expect(driver.requests, hasLength(3));
    expect(tester.widget<Text>(status).data, 'Paused in background');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(driver.requests, hasLength(3));
    // Backgrounding cancels only autoplay, leaving the manually confirmed
    // frame on screen. Resuming must request that same successor again.
    expect(shown(), first + step);
    expect(tester.widget<Text>(status).data, 'Tap Play');
    expect(tester.getRect(find.byType(PineWorkspaceChart)), rect);
    expect(tester.widget<PreviewAction>(by('preview34-deep-replay-play')).label,
        'Resume Replay');
    expect(find.descendant(of: by('preview34-replay-set-stop'),
        matching: find.byType(Icon)), findsNothing);
    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(seconds: 1));
    expect(driver.requests.map((r) => r.$1),
        [first, first + step, first + 2 * step, first + 2 * step]);
    driver.requests.last.$2.complete([bar(first + 2 * step)]);
    await tester.pump();
    expect(shown(), first + 2 * step);
    expect(tester.widget<Text>(status).data, 'Playing');
    await tester.pump(const Duration(seconds: 1));
    expect(driver.requests.last.$1, stop);
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(shown(), stop);
    expect(tester.widget<Text>(status).data, 'Archive end reached');
    expect(tester.takeException(), isNull);
  });

  testWidgets('UTC playback stop does not seek ahead, overshoot, or gate manual steps',
      (tester) async {
    final driver = Driver();
    await tester.binding.setSurfaceSize(const Size(320, 650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    Future<void> select(String control, String utc) async {
      await tester.tap(by(control));
      await tester.pumpAndSettle();
      await tester.enterText(by('preview34-history-date-input'), utc);
      await tester.pumpAndSettle();
      await tester.tap(by('preview34-history-date-submit'));
      await tester.pumpAndSettle();
    }

    await select('preview34-deep-replay-date', '2026-12-13 13:20');
    final first = stop - 3 * step;
    driver.requests.single.$2.complete([bar(first)]);
    await tester.pumpAndSettle();
    await select('preview34-replay-set-stop', '2026-12-13 13:25');
    expect(driver.requests, hasLength(1));
    expect(by('preview34-replay-stop-status'), findsOneWidget);
    await tester.tap(by('preview34-deep-replay-play'));
    await tester.pump(const Duration(seconds: 1));
    expect(driver.requests.map((entry) => entry.$1), [first, first + step]);
    driver.requests.last.$2.complete([bar(first + step)]);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(driver.requests, hasLength(2));
    expect(tester.widget<PreviewAction>(by('preview34-deep-replay-play')).onPressed, isNull);
    expect(tester.widget<Text>(by('preview34-replay-stop-status')).data, contains('reached'));
    await tester.tap(by('preview34-deep-replay-next'));
    await tester.pump();
    expect(driver.requests.last.$1, first + 2 * step);
    driver.requests.last.$2.complete([bar(first + 2 * step)]);
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-replay-clear-stop'));
    await tester.pumpAndSettle();
    expect(by('preview34-replay-stop-status'), findsNothing);
    expect(tester.widget<PreviewAction>(by('preview34-deep-replay-play')).onPressed,
        isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final background in [false, true]) {
    testWidgets('${background ? 'backgrounding' : 'explicit pause'} rejects an in-flight autoplay frame',
        (tester) async {
      final driver = Driver();
      await tester.binding.setSurfaceSize(const Size(320, 620));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
      ));
      Finder by(String value) => find.byKey(ValueKey(value));
      Future<void> tap(String value) => tester.tap(by(value));
      int shown() => tester.widget<PineWorkspaceChart>(
          find.byType(PineWorkspaceChart)).historicalCandles.last.closeUtcMs;
      await tap('preview34-deep-replay-date');
      await tester.pumpAndSettle();
      await tester.enterText(by('preview34-history-date-input'), '2026-12-13 13:20');
      await tester.pumpAndSettle();
      await tap('preview34-history-date-submit');
      await tester.pumpAndSettle();
      final first = stop - 3 * step;
      driver.requests.single.$2.complete([bar(first)]);
      await tester.pumpAndSettle();
      final chart = tester.element(find.byType(PineWorkspaceChart));
      await tap('preview34-deep-replay-speed'); // 2x, one real step per 500 ms.
      await tap('preview34-deep-replay-play');
      await tester.pump(const Duration(milliseconds: 500));
      final inFlight = driver.requests.last;
      expect(inFlight.$1, first + step);
      final beforePause = driver.cancels;
      if (background) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      } else {
        await tap('preview34-deep-replay-play');
      }
      await tester.pump();
      expect(driver.cancels, beforePause + 1);
      expect(shown(), first);
      expect(tester.widget<PreviewAction>(by('preview34-deep-replay-play')).onPressed, isNull);
      expect(tester.widget<PreviewAction>(by('preview34-deep-replay-next')).onPressed, isNull);
      inFlight.$2.complete([bar(first + step)]);
      await tester.pumpAndSettle();
      expect(shown(), first);
      expect(tester.element(find.byType(PineWorkspaceChart)), same(chart));
      if (background) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 2));
      expect(driver.requests, hasLength(2));
      await tap('preview34-deep-replay-play');
      await tester.pump(const Duration(milliseconds: 499));
      expect(driver.requests, hasLength(2));
      await tester.pump(const Duration(milliseconds: 1));
      expect(driver.requests.map((r) => r.$1), [first, first + step, first + step]);
      driver.requests.last.$2.complete([bar(first + step)]);
      await tester.pump();
      expect(shown(), first + step);
      await tap('preview34-deep-replay-play');
      await tester.pumpAndSettle();
      expect(driver.requests, hasLength(3));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cancelled forward lookup keeps and resumes from verified cursor',
      (tester) async {
    final driver = Driver();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    Future<void> tap(String value) => tester.tap(by(value));
    await tap('preview34-deep-replay-date');
    await tester.pumpAndSettle();
    await tester.enterText(
        by('preview34-history-date-input'), '2026-12-13 13:20');
    await tester.pumpAndSettle();
    await tap('preview34-history-date-submit');
    await tester.pumpAndSettle();
    final first = stop - 3 * step;
    final chart = find.byType(PineWorkspaceChart);
    int shown() => tester
        .widget<PineWorkspaceChart>(chart)
        .historicalCandles
        .last
        .closeUtcMs;
    driver.requests.single.$2.complete([bar(first)]);
    await tester.pumpAndSettle();

    await tap('preview34-deep-replay-next');
    await tester.pump();
    await tap('preview34-deep-replay-cancel');
    await tester.pump();
    expect(shown(), first);
    expect(
      tester.widget<PreviewAction>(by('preview34-deep-replay-next')).onPressed,
      isNull,
    );
    // A native result delivered after cancel must not replace the visible frame.
    driver.requests.last.$2.complete([bar(first + step)]);
    await tester.pumpAndSettle();
    expect(shown(), first);
    expect(by('preview34-deep-replay-retry'), findsNothing);

    await tap('preview34-deep-replay-next');
    await tester.pump();
    expect(
        driver.requests.map((r) => r.$1), [first, first + step, first + step]);
    driver.requests.last.$2.complete([bar(first + step)]);
    await tester.pumpAndSettle();
    expect(shown(), first + step);
    expect(tester.takeException(), isNull);
  });

  testWidgets('checkpoint save and rejection retain the verified position',
      (tester) async {
    final driver = StrategyDriver();
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Preview34DeepReplayPane(driver: driver, onExit: () {}),
      ),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    await tester.tap(by('preview34-deep-replay-date'));
    await tester.pumpAndSettle();
    await tester.enterText(
        by('preview34-history-date-input'), '2026-12-13 13:35');
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-history-date-submit'));
    await tester.pumpAndSettle();
    expect(driver.requests.single.$1, stop);
    driver.outcome =
        (cursor: 3, anchor: null, checkpointSaved: false, equity: '100.50');
    driver.requests.single.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    final chart = find.byType(PineWorkspaceChart);
    final rect = tester.getRect(chart);
    final save = by('preview34-strategy-replay-save');
    final anchor = by('preview34-strategy-replay-anchor');
    expect(tester.widget<Text>(anchor).data, 'From archive start');
    driver.canConfirmCheckpoint = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    expect(save, findsNothing);
    driver.canConfirmCheckpoint = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    expect(save, findsOneWidget);

    await tester.tap(save);
    await tester.pump();
    expect(driver.persistence, [false, true]);
    expect(tester.widget<Text>(anchor).data, 'Saving…');
    expect(tester.getRect(chart), rect);

    driver.requests.last.$2.completeError(StateError('disk budget'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(anchor).data, 'Point not saved');
    expect(tester.getRect(chart), rect);
    expect(
        tester
            .widget<PineWorkspaceChart>(chart)
            .historicalCandles
            .last
            .closeUtcMs,
        stop);
    expect(tester.widget<PreviewAction>(save).onPressed, isNotNull);

    await tester.tap(save);
    await tester.pump();
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(anchor).data, 'Point not saved');
    expect(tester.getRect(chart), rect);

    await tester.tap(save);
    await tester.pump();
    driver.outcome =
        (cursor: 3, anchor: 3, checkpointSaved: true, equity: '100.50');
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(anchor).data, 'Point saved');
    expect(tester.widget<PreviewAction>(save).onPressed, isNull);
    expect(tester.getRect(chart), rect);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback serializes verified candles and stops at gaps',
      (tester) async {
    final driver = Driver();
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Preview34DeepReplayPane(driver: driver, onExit: () {})),
    ));
    Finder by(String value) => find.byKey(ValueKey(value));
    Future<void> tap(String value) => tester.tap(by(value));
    await tap('preview34-deep-replay-date');
    await tester.pumpAndSettle();
    await tester.enterText(
        by('preview34-history-date-input'), '2026-12-13 13:20');
    await tester.pumpAndSettle();
    await tap('preview34-history-date-submit');
    await tester.pumpAndSettle();
    final first = stop - 3 * step;
    expect(driver.requests.single.$1, first);
    driver.requests.single.$2.complete([bar(first)]);
    await tester.pumpAndSettle();
    final chart = find.byType(PineWorkspaceChart);
    final chartRect = tester.getRect(chart);
    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(milliseconds: 100));
    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(seconds: 2));
    expect(driver.requests, hasLength(1));
    await tap('preview34-deep-replay-speed');
    await tap('preview34-deep-replay-speed');
    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(milliseconds: 249));
    expect(driver.requests, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(driver.requests.last.$1, first + step);
    await tester.pump(const Duration(seconds: 3));
    expect(driver.requests, hasLength(2));
    expect(tester.getRect(chart), chartRect);
    expect(
      tester
          .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
          .historicalCandles
          .last
          .closeUtcMs,
      first,
    );
    driver.requests.last.$2.complete([bar(first + step)]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(driver.requests.last.$1, first + 2 * step);
    driver.requests.last.$2.complete(const []);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsOneWidget);
    expect(tester.getRect(chart), chartRect);
    expect(
      tester
          .widget<PineWorkspaceChart>(chart)
          .historicalCandles
          .last
          .closeUtcMs,
      first + step,
    );
    expect(
      find.text('Seek failed · showing the last verified position'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
    expect(driver.requests, hasLength(3));
    await tap('preview34-deep-replay-retry');
    await tester.pumpAndSettle();
    expect(driver.requests.last.$1, first + 2 * step);
    driver.requests.last.$2.complete([bar(first + 2 * step)]);
    await tester.pumpAndSettle();
    await tap('preview34-deep-replay-play');
    await tester.pump(const Duration(milliseconds: 250));
    expect(driver.requests.last.$1, stop);
    driver.requests.last.$2.complete([bar(stop)]);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(driver.requests.map((request) => request.$1),
        [first, first + step, first + 2 * step, first + 2 * step, stop]);
    expect(
        tester
            .widget<PreviewAction>(by('preview34-deep-replay-play'))
            .onPressed,
        isNull);
    expect(tester.takeException(), isNull);
  });
}
