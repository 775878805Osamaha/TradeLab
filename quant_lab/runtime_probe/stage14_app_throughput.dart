import 'dart:convert';

import '../../flutter_app/lib/pine_runtime/pine_runtime.dart';

Future<void> main(List<String> args) async {
  final [bridge, home, modules] = args;
  final service = await PineRuntimeService.start(
    bridgePath: bridge,
    pythonHome: home,
    modulesPath: modules,
    workerCount: 2,
    maxQueued: 0,
  );
  final request = PineRequest(
    script: '//@version=6\nindicator("throughput")\nplot(close)',
    symbol: 'SYNTH:BTC',
    timeframe: '1',
    bars: const [
      PineBar(
        openUtcMs: 0,
        closeUtcMs: 60000,
        open: 100,
        high: 101,
        low: 99,
        close: 101,
        volume: 1,
      ),
    ],
  );
  final samples = <int>[];
  String? hash;
  try {
    for (var i = 0; i < 510; i++) {
      final watch = Stopwatch()..start();
      final report = await service.submit(request).result;
      if (i >= 10) samples.add(watch.elapsedMicroseconds);
      hash ??= report.outputSha256;
      if (hash != report.outputSha256) throw StateError('digest drift');
    }
  } finally {
    await service.close();
  }
  samples.sort();
  print(
    jsonEncode({
      'count': samples.length,
      'wall_sum_us': samples.reduce((a, b) => a + b),
      'median_us': samples[249],
      'p95_us': samples[474],
      'p99_us': samples[494],
      'digest': hash,
    }),
  );
}
