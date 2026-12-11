import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

Widget _subject(List<PineWorkspaceLane> lanes, {String locale = 'en'}) =>
    MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: Preview34StrategyResults(lanes: lanes)),
    );

final _paper = PineWorkspaceScript(
  id: 'indexed-paper',
  title: 'Indexed paper strategy',
  kind: PineLaneKind.strategy,
  source: '''
//@version=6
strategy("Indexed paper", process_orders_on_close=true)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==2
    strategy.close("L")
''',
);

void main() {
  final env = Platform.environment;
  final hasNative = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
  ].every((key) => env[key] != null);
  testWidgets('localized empty results do not imply zero trades', (
    tester,
  ) async {
    await tester.pumpWidget(_subject(const [], locale: 'ar'));
    await tester.pumpAndSettle();
    expect(find.text('مختبر الاستراتيجية'), findsOneWidget);
    expect(find.text('لا توجد استراتيجية مُشغّلة على هذا الشارت.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('strategy-view-0')), findsNothing);

    await tester
        .pumpWidget(_subject([PineWorkspaceLane(_paper, error: 'internal')]));
    await tester.pumpAndSettle();
    expect(find.text('Strategy Tester'), findsOneWidget);
    expect(
        find.text('No confirmed simulation results to show.'), findsOneWidget);
    expect(find.text('internal'), findsNothing);
    expect(find.byKey(const ValueKey('strategy-view-0')), findsNothing);
  });

  testWidgets('validated native strategy separates report views and rewinds', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = (await tester.runAsync(
      () => PineRuntimeService.start(
        directJsonWire: true,
        bridgePath: env['TRADELAB_PINE_BRIDGE']!,
        pythonHome: env['TRADELAB_PY_HOME']!,
        modulesPath: env['TRADELAB_PINE_MODULES']!,
      ),
    ))!;
    final manager = PineWorkspaceManager(service);
    addTearDown(service.close);
    addTearDown(manager.close);
    final bars = [
      for (var i = 0; i < 4; i++)
        PineChartCandle(
          TradeCandle(100.0 + i, 102.0 + i, 99.0 + i, 101.0 + i,
              sourceVolume: 10),
          1700000000000 + i * 60000,
          1700000000000 + (i + 1) * 60000,
        ),
    ];
    Future<List<PineWorkspaceLane>> run({int? prefix}) async =>
        (await tester.runAsync(() => manager.evaluate(
              workspace: PineWorkspaceSnapshot([_paper]),
              symbol: 'TEST:PAIR',
              timeframe: '1',
              candles: bars,
              mode: prefix == null ? PineMode.historical : PineMode.replay,
              cursorExclusive: prefix,
            )))!;

    final lanes = await run();
    expect(lanes.single.error, isNull);
    await tester.pumpWidget(_subject(lanes));
    await tester.pumpAndSettle();
    expect(find.text('Realized net profit'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byKey(const ValueKey('strategy-equity-trace')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('strategy-view-1')));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed closes: 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('strategy-equity-trace')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('strategy-view-2')));
    await tester.pumpAndSettle();
    expect(find.text('1–1 / 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strategy-ledger-kind-1')));
    await tester.pumpAndSettle();
    expect(find.text('1–2 / 2'), findsOneWidget);

    final rewound = await run(prefix: 2);
    expect(rewound.single.error, isNull);
    await tester.pumpWidget(_subject(rewound));
    await tester.pumpAndSettle();
    expect(find.text('No closed trades in this range.'), findsOneWidget);
    expect(find.text('1–2 / 2'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !hasNative);
}
