import 'dart:convert';
import 'dart:io';

import '../lib/chart/chart_viewport.dart';
import '../lib/data/tradelab_data.dart';
import '../lib/pine_runtime/pine_chart_adapter.dart';
import '../lib/pine_runtime/pine_chart_session.dart';
import '../lib/pine_runtime/pine_models.dart';
import '../lib/pine_runtime/pine_runtime_service.dart';

void check(bool condition, String label) {
  if (!condition) throw StateError(label);
}

Future<void> main(List<String> args) async {
  final data = jsonDecode(stdin.readLineSync()!) as Map<String, Object?>;
  final service = await PineRuntimeService.start(
    bridgePath: args[0],
    pythonHome: args[1],
    modulesPath: args[2],
  );
  final mainLane = PineChartSession(service, data['script'] as String);
  final replayLane = PineChartSession(service, data['script'] as String);
  final rows = (data['rows'] as List).cast<List>();
  final candles = <PineChartCandle>[
    for (final r in rows)
      PineChartCandle(
        TradeCandle(
          (r[2] as num).toDouble(),
          (r[3] as num).toDouble(),
          (r[4] as num).toDouble(),
          (r[5] as num).toDouble(),
          sourceVolume: (r[6] as num).toDouble(),
        ),
        r[0] as int,
        r[1] as int,
      ),
  ];
  // The future sentinel cannot even be converted to a PineBar. Replay must
  // not validate/send any future tail when evaluating a visible prefix.
  final contaminated = [
    ...candles.take(2),
    const PineChartCandle(TradeCandle(1, 2, 1, 2), 120000, 180000),
  ];
  Future<PineChartRun> history() =>
      mainLane.evaluate(symbol: 'TEST:PAIR', timeframe: '1', supplied: candles);
  Future<PineChartRun> replay() => replayLane.evaluate(
    symbol: 'TEST:PAIR',
    timeframe: '1',
    supplied: contaminated,
    mode: PineMode.replay,
    cursorExclusive: 2,
  );
  try {
    final lanes = await Future.wait([history(), replay()]);
    check(
      lanes[0].result.outputSha256 == (data['history'] as Map)['output_sha256'],
      'direct history digest',
    );
    check(
      lanes[1].result.outputSha256 == (data['replay'] as Map)['output_sha256'],
      'direct replay digest',
    );
    const scale = ChartPriceScale(100, 140, 80);
    final unpanned = lanes[0].project(const ChartViewport(), scale, 100);
    final panned = lanes[0].project(
      const ChartViewport(scrollBars: 1),
      scale,
      100,
    );
    check(
      unpanned.fills.length == 2 && panned.fills.length == 2,
      'immutable two simulated markers',
    );
    check(
      unpanned.fills.first.x + 10 == panned.fills.first.x,
      'pan reprojects already computed data',
    );
    mainLane.setSource('bad code');
    try {
      await history();
      throw StateError('compile failure expected');
    } on PineDiagnostic catch (d) {
      check(d.phase == 'compile', 'typed error from worker');
    }
    mainLane.setSource(data['script'] as String);
    check(
      (await history()).result.outputSha256 == lanes[0].result.outputSha256,
      'session recovers original digest',
    );
    mainLane.close();
    check(
      (await replay()).result.outputSha256 == lanes[1].result.outputSha256,
      'closing one lane keeps sibling available',
    );
  } finally {
    mainLane.close();
    replayLane.close();
    await service.close();
  }
  stdout.writeln(
    'Native C/CPython → Dart FFI → chart session: 8 assertions passed',
  );
}
