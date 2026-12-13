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

void main() {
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
    expect(requested.map((uri) => uri.host), everyElement('api.binance.com'));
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
    await tester.tap(find.byKey(const Key('preview34-deep-replay-cancel')));
    await tester.pump();
    driver.requests.last.$2.complete([bar(stop - step)]);
    await tester.pumpAndSettle();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.tap(find.byKey(const Key('preview34-deep-replay-retry')));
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
}
