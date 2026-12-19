import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _first = 1800000000000;
const _step = 300000;

PreviewFixture _page(TradeSymbol symbol, int first, {int count = 2}) => PreviewFixture(
  'Fixture market',
  'BINANCE:${symbol.code}',
  '5',
  [
    for (var i = 0; i < count; i++)
      PineChartCandle(
        const TradeCandle(2, 3, 1, 2, sourceVolume: 4),
        first + i * _step,
        first + (i + 1) * _step,
      ),
  ],
  const [],
  null,
);

void main() {
  testWidgets('paging replaces only with a verified adjacent confirmed window',
      (tester) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final requests = <int>[];
    var latest = 0;
    var valid = true;
    const older = Key('preview34-history-older');
    const newest = Key('preview34-history-newest');
    PineWorkspaceChart chart() => tester.widget(find.byType(PineWorkspaceChart));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (symbol, interval) async {
        latest++;
        return _page(symbol, _first);
      },
      loadOlderMarket: (symbol, interval, first) async {
        requests.add(first);
        return _page(symbol, valid ? first - 2 * _step : first);
      },
    ))));
    await tester.pumpAndSettle();
    expect(chart().historicalCandles.first.openUtcMs, _first);
    expect(find.byKey(newest), findsNothing);

    await tester.tap(find.byKey(older));
    await tester.pumpAndSettle();
    expect(requests, [_first]);
    expect(chart().historicalCandles.length, 4);
    expect(chart().historicalCandles[1].closeUtcMs, _first);
    expect(chart().historicalCandles[2].openUtcMs, _first);
    expect(chart().confirmedLiveIntervalMs, isNull);
    expect(find.byKey(newest), findsOneWidget);

    valid = false;
    await tester.tap(find.byKey(older));
    await tester.pumpAndSettle();
    expect(chart().historicalCandles.first.openUtcMs, _first - 2 * _step);
    expect(find.textContaining('Current page kept'), findsOneWidget);

    await tester.tap(find.byKey(newest));
    await tester.pumpAndSettle();
    expect(latest, 2);
    expect(chart().historicalCandles.first.openUtcMs, _first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('older edge coalesces and slides two bounded overlapping windows',
      (tester) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final attempts = <int>[];
    final pending = <Completer<PreviewFixture>>[];
    final btc = tradeSymbols.firstWhere((item) => item.code == 'BTCUSDT');
    PineWorkspaceChart chart() => tester.widget(find.byType(PineWorkspaceChart));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (symbol, interval) async => _page(symbol, _first, count: 256),
      loadOlderMarket: (symbol, interval, anchor) {
        attempts.add(anchor);
        final request = Completer<PreviewFixture>();
        pending.add(request);
        return request.future;
      },
    ))));
    await tester.pumpAndSettle();

    final initial = chart();
    final firstObject = initial.historicalCandles.first;
    initial.onRequestOlderHistory!();
    initial.onRequestOlderHistory!();
    expect(attempts, [_first]);
    final firstOld = _first - 128 * _step;
    pending.first.complete(_page(btc, firstOld, count: 128));
    await tester.pumpAndSettle();
    final history = chart();
    expect(history.key, initial.key);
    expect(history.historicalCandles.length, 256);
    expect(history.historicalCandles[128], same(firstObject));
    expect(history.historicalCandles.last.openUtcMs, _first + 127 * _step);
    expect(history.confirmedLiveIntervalMs, isNull);

    final secondOld = firstOld - 128 * _step;
    history.onRequestOlderHistory!();
    expect(attempts, [_first, firstOld]);
    pending.last.complete(_page(btc, secondOld, count: 128));
    await tester.pumpAndSettle();
    expect(chart().historicalCandles.first.openUtcMs, secondOld);
    expect(chart().historicalCandles[128], same(history.historicalCandles.first));
    expect(chart().historicalCandles.length, 256);
    expect(tester.takeException(), isNull);
  });

  testWidgets('older edge cancellation and offline retry cannot publish stale pages',
      (tester) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final pending = <Completer<PreviewFixture>>[];
    final btc = tradeSymbols.firstWhere((item) => item.code == 'BTCUSDT');
    PineWorkspaceChart chart() => tester.widget(find.byType(PineWorkspaceChart));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (symbol, interval) async => _page(symbol, _first),
      loadOlderMarket: (symbol, interval, anchor) {
        final request = Completer<PreviewFixture>();
        pending.add(request);
        return request.future;
      },
    ))));
    await tester.pumpAndSettle();

    chart().onRequestOlderHistory!();
    chart().onCancelOlderHistory!();
    chart().onRequestOlderHistory!();
    expect(pending, hasLength(2));
    pending.first.complete(_page(btc, _first - 2 * _step));
    await tester.pump();
    expect(chart().historicalCandles.first.openUtcMs, _first);
    pending[1].completeError(StateError('Fixture offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Current page kept'), findsOneWidget);
    chart().onRequestOlderHistory!();
    expect(pending, hasLength(2), reason: 'No automatic retry storm at same edge');

    await tester.tap(find.byKey(const Key('preview34-history-older')));
    await tester.pump();
    expect(pending, hasLength(3), reason: 'Explicit retry is still available');
    pending.last.complete(_page(btc, _first - 2 * _step));
    await tester.pumpAndSettle();
    expect(chart().historicalCandles.first.openUtcMs, _first - 2 * _step);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late market history never replaces a cTrader-only symbol',
      (tester) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final blocked = Completer<PreviewFixture>();
    final btc = tradeSymbols.firstWhere((item) => item.code == 'BTCUSDT');
    final gold = tradeSymbols.firstWhere((item) => item.code == 'XAUUSD');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Preview34ChartScreen(
      active: true,
      symbols: symbols,
      onAccount: () {},
      onImmersive: (_) {},
      loadMarket: (symbol, interval) async => _page(symbol, _first),
      loadOlderMarket: (symbol, interval, anchor) => blocked.future,
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-history-older')));
    await tester.pump();
    symbols.value = gold;
    await tester.pump();
    await tester.pump();
    blocked.complete(_page(btc, _first - 2 * _step));
    await tester.pumpAndSettle();
    expect(find.textContaining('Read-only access is disabled'), findsOneWidget);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
