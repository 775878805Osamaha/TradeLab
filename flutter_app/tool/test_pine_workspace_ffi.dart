import 'dart:convert';
import 'dart:io';

import '../lib/data/tradelab_data.dart';
import '../lib/pine_runtime/pine_chart_adapter.dart';
import '../lib/pine_runtime/pine_models.dart';
import '../lib/pine_runtime/pine_runtime_service.dart';
import '../lib/pine_runtime/pine_strategy_report.dart';
import '../lib/pine_runtime/pine_workspace.dart';

int checked = 0;
void check(bool value, String name) {
  if (!value) throw StateError(name);
  checked++;
}

Future<void> main(List<String> args) async {
  final fixture = jsonDecode(stdin.readLineSync()!) as Map<String, Object?>;
  final service = await PineRuntimeService.start(
    directJsonWire: true,
    bridgePath: args[0],
    pythonHome: args[1],
    modulesPath: args[2],
  );
  final manager = PineWorkspaceManager(service);
  final folder = await Directory.systemTemp.createTemp('pine-editor-test-');
  final file = File('${folder.path}/private.json');
  final store = PineWorkspaceStore(file);
  const indicatorId = 'my-indicator';
  const strategyId = 'my-paper-strategy';
  final candles = [
    for (final row in (fixture['rows'] as List).cast<List>())
      PineChartCandle(
        TradeCandle(
          (row[2] as num).toDouble(),
          (row[3] as num).toDouble(),
          (row[4] as num).toDouble(),
          (row[5] as num).toDouble(),
          sourceVolume: (row[6] as num).toDouble(),
        ),
        row[0] as int,
        row[1] as int,
      ),
  ];
  PineWorkspaceScript indicator(num input) => PineWorkspaceScript(
    id: indicatorId,
    title: 'مؤشر',
    source: fixture['indicator'] as String,
    kind: PineLaneKind.indicator,
    inputs: {'Multiplier': input},
  );
  final strategy = PineWorkspaceScript(
    id: strategyId,
    title: 'ورقي',
    source: fixture['strategy'] as String,
    kind: PineLaneKind.strategy,
  );
  final broken = PineWorkspaceScript(
    id: 'broken',
    title: 'Broken',
    source: 'invalid syntax**',
    kind: PineLaneKind.indicator,
  );
  final unscheduled = PineWorkspaceScript(
    id: 'disabled',
    title: 'Disabled',
    source: 'invalid syntax**',
    kind: PineLaneKind.indicator,
    enabled: false,
  );

  Future<List<PineWorkspaceLane>> evaluate(
    PineWorkspaceSnapshot workspace, {
    String symbol = 'TEST:PAIR',
    String timeframe = '1',
    int? edge,
  }) => manager.evaluate(
    workspace: workspace,
    symbol: symbol,
    timeframe: timeframe,
    candles: edge == null
        ? candles
        : [
            ...candles.take(edge),
            // Not even a valid market candle. A causal prefix ignores it.
            const PineChartCandle(TradeCandle(5, 4, 3, 3), 0, 1),
          ],
    mode: edge == null ? PineMode.historical : PineMode.replay,
    cursorExclusive: edge,
  );

  try {
    check((await store.load()).scripts.isEmpty, 'empty store');
    final original = PineWorkspaceSnapshot([
      indicator(2),
      strategy,
      broken,
      unscheduled,
    ]);
    await store.save(original);
    final restored = await PineWorkspaceStore(file).load();
    check(restored.scripts.length == 4, 'persisted and reopened four scripts');
    check(restored.scripts.first.title == 'مؤشر', 'UTF-8 source/title');
    check(restored.scripts.first.inputs['Multiplier'] == 2, 'persisted inputs');
    check(!restored.scripts.last.enabled, 'persisted disabled state');
    final lanes = await evaluate(restored);
    check(lanes.length == 3, 'disabled script isn’t scheduled');
    check(
      lanes.first.run?.result.outputSha256 == fixture['indicator_hash'],
      'indicator direct-Python hash: actual=${lanes.first.run?.result.outputSha256}, error=${lanes.first.error}',
    );
    check(
      lanes[1].run?.result.outputSha256 == fixture['strategy_hash'],
      'simulated strategy direct-Python hash: actual=${lanes[1].run?.result.outputSha256}, error=${lanes[1].error}',
    );
    check(
      lanes[2].error is PineDiagnostic &&
          (lanes[2].error as PineDiagnostic).phase == 'compile',
      'fault isolated to one script',
    );
    final brokerResult = lanes[1].run!.result;
    final report = PineStrategyReport.fromResult(brokerResult)!;
    final observed = PineStrategyReport.fromResult(
      PineResult.fromWire({
        'version': 1,
        'ok': true,
        'cursor': {'mode': 'historical'},
        'timing': <String, Object?>{},
        'output_sha256': brokerResult.outputSha256,
        'source_sha256': brokerResult.sourceSha256,
        'events': [
          for (final (i, equity) in ['100', '120', '90', '105'].indexed)
            {
              'strategy': {
                'time_close': i + 1,
                'post_fill': {
                  'equity': equity,
                  'netprofit': '0',
                  'openprofit': '0',
                  'fills': [],
                  'new_closed': [],
                  'closed_count': 0,
                },
              },
            },
        ],
      }, expectedMode: PineMode.historical),
    )!.closeMetrics;
    check(
      observed.amount == 30 && observed.percent == 25,
      'close-only drawdown follows historical peak, not ending equity',
    );
    check(report.equity.length == 4, 'four confirmed equity points');
    check(report.equity.last.equity == '100010.00', 'exact final equity text');
    check(
      report.closed.length == 1 && report.fills.length == 2,
      'receipt contains one close and exactly two fills',
    );
    check(report.closed.single['net_profit'] == '10.00', 'exact closed P&L');
    final metrics = report.closeMetrics;
    check(
      metrics.wins == 1 &&
          metrics.losses == 0 &&
          metrics.flat == 0 &&
          metrics.amount == 0 &&
          metrics.percent == 0,
      'strategy tester metrics derive from the exact confirmed C/CPython ledger',
    );
    check(
      PineStrategyReport.fromResult(lanes.first.run!.result) == null,
      'indicator does not fabricate a paper report',
    );
    final edited = restored
        .upsert(indicator(3))
        .remove('broken')
        .remove(strategyId);
    final savingFirst = store.save(restored);
    final savingLast = store.save(edited);
    await Future.wait([savingFirst, savingLast]);
    final editedOnDisk = await store.load();
    check(editedOnDisk.scripts.length == 2, 'serial saves last write wins');
    check(
      editedOnDisk.scripts.first.inputs['Multiplier'] == 3,
      'edited input on disk',
    );
    final last = await evaluate(
      editedOnDisk,
      symbol: 'OTHER:PAIR',
      timeframe: '5',
    );
    check(last.length == 1, 'removed strategy is not evaluated');
    check(
      last.single.run?.result.outputSha256 == fixture['edited_hash'],
      'symbol/timeframe and input changes are evaluated without old state',
    );
    check(last.single.run?.symbol == 'OTHER:PAIR', 'new symbol receipt');
    check(last.single.run?.timeframe == '5', 'new timeframe receipt');
    final replay = await evaluate(editedOnDisk, edge: 2);
    check(
      replay.single.run?.result.outputSha256 == fixture['prefix_hash'],
      'causal replay ignores invalid suffix and matches direct Python',
    );
    final preceding = evaluate(restored)
        .then((_) => false, onError: (Object e) => e is PineCancelled);
    final replacement = evaluate(
      editedOnDisk,
      symbol: 'OTHER:PAIR',
      timeframe: '5',
    );
    check(await preceding, 'superseded generation never publishes');
    check(
      (await replacement).single.run?.result.outputSha256 ==
          fixture['edited_hash'],
      'latest worker result survives invalidation',
    );
    final wrongLane = PineWorkspaceSnapshot([
      PineWorkspaceScript(
        id: 'wrong',
        title: 'Wrong',
        source: strategy.source,
        kind: PineLaneKind.indicator,
      ),
    ]);
    final wrong = (await evaluate(wrongLane)).single;
    check(wrong.run == null && wrong.error is PineDiagnostic, 'lane mismatch');
    await file.writeAsString('{"version":99}');
    try {
      await store.load();
      throw StateError('version should not load');
    } on FormatException {
      check(
        await file.readAsString() == '{"version":99}',
        'corrupt data preserved for recovery',
      );
    }
    await store.save(original);
    check((await store.load()).scripts.length == 4, 'store recovers on save');
    manager.close();
    try {
      await evaluate(restored);
      throw ArgumentError('closed manager accepted a job');
    } on StateError {
      checked++;
    }
  } finally {
    manager.close();
    await service.close();
    await folder.delete(recursive: true);
  }
  stdout.writeln(jsonEncode({'assertions': checked, 'ok': true}));
}
