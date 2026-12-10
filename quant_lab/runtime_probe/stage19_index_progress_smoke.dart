import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_replay_process.dart';

Future<void> main(List<String> args) async {
  // Input is the bounded synthetic test vector from the test parent.
  final wire =
      jsonDecode(File(args[3]).readAsStringSync()) as Map<String, dynamic>;
  final series = Map<String, Object?>.from(wire['series'] as Map);
  final scripts = (wire['scripts'] as List)
      .map((script) => Map<String, Object?>.from(script as Map))
      .toList(growable: false);
  Future<PineReplayProcess> open() async {
    final child = await PineReplayProcess.start(
      executable: args[0],
      arguments: ['-m', 'runtime_probe.replay_worker'],
      environment: {
        'PYTHONPATH': args[1],
        'PYTHONDONTWRITEBYTECODE': '1',
        'TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR': args[2],
        'TRADELAB_REPLAY_INDEX_AUTHORIZED_PREFIX': args[4],
        if (args.length == 6) 'TRADELAB_REPLAY_PRIVATE_PACK_SPAN': args[5],
      },
    );
    final result = await child.open(
      series: series,
      scripts: scripts,
      stride: wire['stride'] as int,
      checkpoints: wire['checkpoints'] as int,
    );
    if (result['ok'] != true) throw StateError('Failed to open smoke route');
    return child;
  }

  final completed = <List<int>>[];
  final worker = await open();
  try {
    final first = await worker.seek(4);
    final built = await worker.prepareIndex([
      8,
      16,
      24,
    ], onProgress: (done, total) => completed.add([done, total]));
    if (first['cursor'] != 4 ||
        built['cursor'] != 4 ||
        built['indexed_targets'] != 3) {
      throw StateError('Indexing changed the visible worker cursor');
    }
  } finally {
    await worker.dispose();
  }

  final replacement = await open();
  try {
    final recovered = await replacement.seek(24);
    final frame = recovered['frame'] as Map;
    stdout.writeln(
      jsonEncode({
        'counts': completed,
        'processed': frame['processed_bars'],
        'restored': frame['checkpoint_cursor'],
      }),
    );
  } finally {
    await replacement.dispose();
  }
}
