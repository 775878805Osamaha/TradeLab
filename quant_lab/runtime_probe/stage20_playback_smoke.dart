import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_replay_playback.dart';
import '../../flutter_app/lib/pine_runtime/pine_replay_process.dart';

void check(bool value, String label) {
  if (!value) throw StateError(label);
}

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 120; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  throw StateError('playback smoke timed out');
}

Map<String, Object?> receipt(int target, [int length = 50]) => {
  'ok': true,
  'cursor': target,
  'length': length,
  'frame': <String, Object?>{'cursor': target, 'scripts': <Object?>[]},
  'drawings': <String, Object?>{'lane': <Object?>[]},
};

final class ControlledWorker implements PineReplayPlaybackWorker {
  final seeks = <int>[];
  Completer<Map<String, Object?>>? pending;
  bool closed = false;

  @override
  Future<Map<String, Object?>> seek(int cursor) {
    if (closed) throw StateError('seek on retired worker');
    seeks.add(cursor);
    pending = Completer<Map<String, Object?>>();
    return pending!.future;
  }

  @override
  Future<void> dispose() async {
    closed = true;
    final waiter = pending;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(StateError('retired transport'));
    }
  }
}

Future<void> main(List<String> args) async {
  var lane = PineReplayPlayback(onChanged: () {});
  final first = ControlledWorker();
  final second = ControlledWorker();
  final replacement = ControlledWorker();
  var opens = 0;
  lane.setBinding(
    PineReplayPlaybackBinding(
      symbol: 'X:A',
      timeframe: '1',
      length: 50,
      openWorker: () async => first,
    ),
  );
  lane.seek(8);
  await until(() => first.seeks.isNotEmpty);
  lane.seek(10);
  lane.seek(12);
  first.pending!.complete(receipt(8));
  await until(() => first.seeks.length == 2);
  check(
    lane.frame == null && first.seeks.join(',') == '8,12',
    'stale scrub published',
  );
  first.pending!.complete(receipt(12));
  await until(() => lane.frame?.cursor == 12 && !lane.busy);
  lane.seek(14);
  await until(() => first.seeks.length == 3);
  lane.setBinding(
    PineReplayPlaybackBinding(
      symbol: 'X:A',
      timeframe: '1',
      length: 36,
      openWorker: () async => ++opens == 1 ? second : replacement,
    ),
  );
  lane.seek(6);
  check(lane.frame == null, 'old context persisted');
  await until(() => second.seeks.isNotEmpty);
  check(first.closed && second.seeks.single == 6, 'old generation not closed');
  second.pending!.complete(receipt(7, 36)); // wrong cursor must not publish
  await until(() => lane.failed && !lane.busy);
  check(lane.frame == null && second.closed, 'bad protocol frame leaked');
  lane.seek(6);
  await until(() => replacement.seeks.isNotEmpty);
  replacement.pending!.complete(receipt(6, 36));
  await until(() => lane.frame?.cursor == 6 && !lane.busy);
  replacement.seeks.clear();
  lane.seek(10);
  await until(() => replacement.seeks.isNotEmpty);
  lane.cancel();
  await until(() => !lane.busy);
  check(lane.frame?.cursor == 6 && replacement.closed, 'cancel mispublished');
  lane.dispose();

  // Real worker transport plus two indicators. No application chart changes.
  final market = <Object?>[
    for (var i = 0; i < 24; i++)
      <Object?>[
        i * 60000,
        (i + 1) * 60000,
        i + 1,
        i + 1,
        i + 1,
        i + 1,
        10,
        true,
      ],
  ];
  final worker = await PineReplayProcess.start(
    executable: args[0],
    arguments: ['-m', 'runtime_probe.replay_worker'],
    environment: {'PYTHONPATH': args[1], 'PYTHONDONTWRITEBYTECODE': '1'},
  );
  try {
    final opened = await worker.open(
      series: {'symbol': 'X:A', 'timeframe': '1', 'rows': market},
      scripts: [
        for (final key in ['a', 'b'])
          {
            'key': key,
            'source': '//@version=6\nindicator("$key")\nplot(close)',
            'inputs': <String, Object?>{},
            'statement_budget': 10000,
          },
      ],
    );
    check(opened['ok'] == true, 'actual worker failed to open');
    lane = PineReplayPlayback(onChanged: () {});
    lane.setBinding(
      PineReplayPlaybackBinding(
        symbol: 'X:A',
        timeframe: '1',
        length: 24,
        openWorker: () async => worker,
      ),
    );
    lane.seek(16);
    await until(() => lane.frame?.cursor == 16 && !lane.busy);
    final frame = lane.frame!;
    check(
      (frame.frame['scripts'] as List).length == 2,
      'two-script frame not delivered',
    );
    lane.seek(4);
    await until(() => lane.frame?.cursor == 4 && !lane.busy);
    lane.dispose();
    print(
      jsonEncode({
        'stale_suppressed': true,
        'retry_initialized': opens == 2,
        'cancel_preserved_cursor': true,
        'real_worker_backward': 4,
        'parallel_lanes': 2,
      }),
    );
  } finally {
    await worker.dispose();
  }
}
