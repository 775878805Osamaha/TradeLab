import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_replay_process.dart';
import '../../flutter_app/lib/pine_runtime/src/replay_open_prepare.dart';

const _limit = 16 * 1024 * 1024;

void _check(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Map<String, Object?> _fields(int size, [String symbol = 'EX:A']) => {
  'series': {
    'symbol': symbol,
    'timeframe': '1',
    'rows': [
      for (var i = 0; i < size; i++)
        [i * 60000, (i + 1) * 60000, i + 1, i + 1, i + 1, i + 1, 1, true],
    ],
  },
  'scripts': [
    {
      'key': 'sma',
      'source': '//@version=6\nindicator("اختبار")\nplot(ta.sma(close, 2))',
      'inputs': <String, Object?>{},
      'statement_budget': 10000,
    },
  ],
  'stride': 8,
  'checkpoints': 4,
};

Future<Map<String, Object?>> _ordinary(
  PineReplayProcess worker,
  Map<String, Object?> fields,
) => worker.open(
  series: fields['series'] as Map<String, Object?>,
  scripts: fields['scripts'] as List<Map<String, Object?>>,
  stride: fields['stride'] as int,
  checkpoints: fields['checkpoints'] as int,
);

Future<void> _fails<T>(Future<Object?> request) async {
  try {
    await request;
  } on Object catch (e) {
    _check(e is T, 'unexpected failure type');
    return;
  }
  throw StateError('expected failure');
}

Future<void> main(List<String> args) async {
  if (args.length != 3 || !{'smoke', 'A', 'B'}.contains(args[2])) {
    throw ArgumentError('Usage: <python> <quant_lab path> <smoke|A|B>');
  }
  final mode = args[2];
  final host = await Directory.systemTemp.createTemp('tl-prepared-open-');
  final file = File('${host.path}/snapshot.json');
  final fields = _fields(mode == 'smoke' ? 48 : 90000);
  final storage = '${host.path}/checkpoints';
  final serialize = Stopwatch()..start();
  await file.writeAsString(jsonEncode(fields), flush: true);
  serialize.stop();
  Future<PineReplayProcess> start() => PineReplayProcess.start(
    executable: args[0],
    arguments: ['-m', 'runtime_probe.replay_worker'],
    environment: {
      'PYTHONPATH': args[1],
      'PYTHONDONTWRITEBYTECODE': '1',
      if (mode == 'smoke') 'TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR': storage,
    },
    commandTimeout: const Duration(seconds: 15),
  );

  var worker = await start();
  try {
    if (mode != 'smoke') {
      final records = <Map<String, int>>[];
      Object? parity;
      // Repeated dispatch uses the same feed, compilation and child lifecycle
      // on both arms. Preparation of the existing file is reported separately.
      for (var i = 0; i < 9; i++) {
        final watch = Stopwatch()..start();
        var last = 0, gap = 0;
        final ticker = Timer.periodic(const Duration(milliseconds: 2), (_) {
          final now = watch.elapsedMicroseconds;
          if (now - last > gap) gap = now - last;
          last = now;
        });
        final reply = await (mode == 'A'
            ? _ordinary(worker, fields)
            : worker.openPrepared(file));
        final elapsed = watch.elapsedMicroseconds;
        ticker.cancel();
        if (elapsed - last > gap) gap = elapsed - last;
        _check(
          reply['generation'] == 1 + i && reply['length'] == 90000,
          'open',
        );
        if (i >= 2) {
          records.add({
            'wall_us': elapsed,
            'max_event_loop_gap_us': gap,
            'rss_bytes': ProcessInfo.currentRss,
            'max_rss_bytes': ProcessInfo.maxRss,
          });
        }
        final frame = await worker.seekFrame(3, 90000);
        parity = frame.frame['scripts'];
      }
      print(
        jsonEncode({
          'arm': mode,
          'snapshot_bytes': await file.length(),
          'snapshot_creation_us': serialize.elapsedMicroseconds,
          'records': records,
          'parity': parity,
        }),
      );
      return;
    }

    _check((await _ordinary(worker, fields))['generation'] == 1, 'normal open');
    final ordinary = await worker.seekFrame(35, 48);
    _check(
      (await worker.openPrepared(file))['generation'] == 2,
      'prepared open',
    );
    final prepared = await worker.seekFrame(35, 48);
    _check(
      jsonEncode(prepared.frame) == jsonEncode(ordinary.frame),
      'frame parity',
    );
    _check(
      jsonEncode(prepared.drawings) == jsonEncode(ordinary.drawings),
      'drawing parity',
    );
    _check(
      (await worker.persistCheckpoint())['checkpoint_bytes'] is int,
      'persist',
    );
    await file.writeAsString('{}\n{"version":1,"command":"close"}');
    await _fails<FormatException>(worker.openPrepared(file));
    _check(
      (await worker.seek(34))['generation'] == 2,
      'unsubmitted line is fenced',
    );
    final overlong = await file.open(mode: FileMode.write);
    try {
      await overlong.truncate(_limit + 1);
    } finally {
      await overlong.close();
    }
    await _fails<FormatException>(worker.openPrepared(file));
    _check(
      (await worker.seek(34))['generation'] == 2,
      'oversize did not dispatch',
    );
    await file.writeAsString(jsonEncode(fields));
    await worker.dispose();
    worker = await start();
    _check(
      (await worker.openPrepared(file))['generation'] == 1,
      'fresh reopen',
    );
    final restored = await worker.seekFrame(35, 48);
    _check(restored.frame['checkpoint_cursor'] == 35, 'restore saved state');
    _check(restored.frame['processed_bars'] == 0, 'no historical reprocessing');
    _check(
      jsonEncode(restored.frame['scripts']) ==
          jsonEncode(ordinary.frame['scripts']),
      'restored plots',
    );
    // Simulate a context switch while open/seek are queued; neither can publish.
    final open = _fails<StateError>(worker.openPrepared(file));
    final seek = _fails<StateError>(worker.seekFrame(2, 48));
    await worker.dispose();
    await Future.wait([open, seek]);
    // Explicitly reproduce cancellation before the preparation isolate begins.
    final preparation = ReplayOpenPreparation(file, 0, _limit);
    final stopped = _fails<StateError>(preparation.bytes);
    preparation.cancel();
    await Future.wait([stopped, preparation.terminated]);
    // Duplicate keys are *not* normalized by the Dart path. The real worker's
    // strict parser rejects the frame, closing this ordered transport.
    await file.writeAsString('{"series":{},${jsonEncode(fields).substring(1)}');
    worker = await start();
    await _fails<FormatException>(worker.openPrepared(file));
    await _fails<StateError>(worker.seek(3));
    print(
      jsonEncode({
        'prepared_open': 'passed',
        'persisted_restore': true,
        'bounds_and_duplicate_rejected': true,
        'close_fenced_and_reaped': true,
      }),
    );
  } finally {
    await worker.dispose();
    await host.delete(recursive: true);
  }
}
