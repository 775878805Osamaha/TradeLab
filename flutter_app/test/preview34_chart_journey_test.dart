import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/main_preview33.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _host = MethodChannel('tradelab.engineering33');

PreviewFixture _fixture(TradeSymbol symbol, String interval, {int count = 80}) {
  // Synthetic prices only in test. The actual entrypoint always uses Binance
  // or a local user-selected fixture; this generator is not in the app.
  final step = (interval == '15m' ? 15 : 5) * 60000;
  return PreviewFixture(
    'Synthetic host acceptance',
    'BINANCE:${symbol.code}',
    '${step ~/ 60000}',
    List.unmodifiable([
      for (var i = 0; i < count; i++)
        PineChartCandle(
          TradeCandle(
            799 + i.toDouble(),
            802 + i.toDouble(),
            798 + i.toDouble(),
            801 + i.toDouble(),
            sourceVolume: 10,
          ),
          1700000000000 + i * step,
          1700000000000 + (i + 1) * step,
        ),
    ]),
    const [],
    null,
  );
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 220; attempt++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Expected integrated preview state was not reached');
}

void main() {
  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every((key) => env[key] != null);

  testWidgets('delayed first symbol cannot overwrite the current chart', (
    tester,
  ) async {
    final btc = Completer<PreviewFixture>();
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onAccount: () {},
            onImmersive: (_) {},
            loadMarket: (symbol, interval) => symbol.code == 'BTCUSDT'
                ? btc.future
                : Future.value(_fixture(symbol, interval)),
          ),
        ),
      ),
    );
    final eth = tradeSymbols.firstWhere((symbol) => symbol.code == 'ETHUSDT');
    symbols.value = eth;
    await tester.pump();
    await tester.pump();
    expect(find.text('ETHUSDT'), findsOneWidget);
    btc.complete(
      _fixture(
        tradeSymbols.firstWhere((symbol) => symbol.code == 'BTCUSDT'),
        '5m',
      ),
    );
    await tester.pump();
    final chart = tester.widget<PineWorkspaceChart>(
      find.byType(PineWorkspaceChart),
    );
    expect(chart.fullWitnessLabel, contains('ETHUSDT'));
    expect(chart.fillAvailableSpace, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'chart tab writes a Pine strategy and uses real C Python Replay',
    (tester) async {
      final workspace = Directory.systemTemp.createTempSync(
        'trade-preview34-real-',
      );
      final symbols = ValueNotifier<TradeSymbol?>(null);
      var fullscreen = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        _host,
        (call) async => switch (call.method) {
          'install' => <String, String>{
              'bridge': env['TRADELAB_PINE_BRIDGE']!,
              'python': env['TRADELAB_PY_HOME']!,
              'modules': env['TRADELAB_PINE_MODULES']!,
              'work': workspace.path,
            },
          _ => null,
        },
      );
      addTearDown(() {
        symbols.dispose();
        messenger.setMockMethodCallHandler(_host, null);
        workspace.deleteSync(recursive: true);
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Preview34ChartScreen(
              active: true,
              symbols: symbols,
              onAccount: () {},
              onImmersive: (value) => fullscreen = value,
              loadMarket: (symbol, interval) async =>
                  _fixture(symbol, interval),
              editScript: (context, snapshot, prior, diagnostic) async =>
                  PineWorkspaceScript(
                id: 'paper-journey',
                title: 'Journey strategy',
                kind: PineLaneKind.strategy,
                source: '''
//@version=6
strategy("Journey", process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==2
    strategy.close("L")
plot(ta.ema(close,20), "Trend", color=color.red)
''',
              ),
            ),
          ),
        ),
      );
      await _waitFor(
        tester,
        () => find.byType(PineWorkspaceChart).evaluate().isNotEmpty,
      );
      expect(
        tester.getSize(find.byKey(const Key('preview34-canvas-area'))).height,
        greaterThan(420),
      );
      await tester.tap(find.byKey(const Key('preview34-fullscreen')));
      await tester.pump();
      expect(fullscreen, isTrue);
      await tester.tap(find.byKey(const Key('preview34-pine')));
      await _waitFor(
        tester,
        () => find.byKey(const Key('preview34-add-pine')).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('preview34-add-pine')));
      await _waitFor(tester, () {
        final f = find.byType(PineWorkspaceChart);
        return f.evaluate().length == 1 &&
            tester.widget<PineWorkspaceChart>(f).lanes.isNotEmpty;
      });
      await tester.pump(const Duration(milliseconds: 350));
      final chart = tester.widget<PineWorkspaceChart>(
        find.byType(PineWorkspaceChart),
      );
      expect(chart.lanes.single.error, isNull);
      expect(chart.lanes.single.run!.result.events.length, 80);
      expect(File('${workspace.path}/editor.json').existsSync(), isTrue);
      await tester.tap(find.byKey(const Key('preview34-replay')));
      await tester.pump();
      expect(find.text('60/80'), findsNothing);
      await _waitFor(tester, () => find.text('60/80').evaluate().isNotEmpty);
      final replay = tester.widget<PineWorkspaceChart>(
        find.byType(PineWorkspaceChart),
      );
      expect(replay.playback!.cursor, 60);
      expect(replay.fillAvailableSpace, isTrue);
      await tester.tap(find.byKey(const Key('preview34-replay-previous')));
      await _waitFor(tester, () => find.text('59/80').evaluate().isNotEmpty);
      await tester.tap(find.byKey(const Key('preview34-replay')));
      await _waitFor(tester, () => find.text('59/80').evaluate().isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
    },
    skip: !hasNative,
  );
}
