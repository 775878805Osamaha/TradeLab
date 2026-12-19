import 'dart:async';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_replay_process.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<void> main(List<String> args) async {
  if (args.length != 2)
    throw ArgumentError('python executable, quant_lab path');
  final rows = [
    for (var i = 0; i < 48; i++)
      [i * 60000, (i + 1) * 60000, i + 1, i + 1, i + 1, i + 1, 1, true],
  ];
  final scripts = [
    {
      'key': 'sma',
      'source': '//@version=6\nindicator("sma")\nplot(ta.sma(close, 2))',
      'inputs': <String, Object?>{},
      'statement_budget': 10000,
    },
  ];
  Future<PineReplayProcess> start([String? storage]) => PineReplayProcess.start(
    executable: args[0],
    arguments: ['-m', 'runtime_probe.replay_worker'],
    environment: {
      'PYTHONPATH': args[1],
      'PYTHONDONTWRITEBYTECODE': '1',
      if (storage != null) 'TRADELAB_REPLAY_PRIVATE_CHECKPOINT_DIR': storage,
    },
  );
  Future<Map<String, Object?>> open(
    PineReplayProcess engine, [
    String symbol = 'X:A',
  ]) => engine.open(
    series: {'symbol': symbol, 'timeframe': '1', 'rows': rows},
    scripts: scripts,
    stride: 8,
    checkpoints: 4,
  );

  var engine = await start();
  try {
    check((await open(engine))['generation'] == 1, 'open');
    check((await engine.seek(40))['cursor'] == 40, 'initial seek');
    final next = await engine.seek(35);
    final frame = next['frame'] as Map;
    check(frame['checkpoint_cursor'] == 32, 'checkpoint anchor');
    check(frame['processed_bars'] == 3, 'bounded restore');
    final tick = (frame['scripts'] as List).first[1] as Map;
    check(tick['plots'][0][1] == 34.5, 'plot parity');
    final both = await Future.wait([engine.forward(), engine.forward()]);
    check(both[0]['cursor'] == 36 && both[1]['cursor'] == 37, 'ordered queue');
    check((await open(engine, 'X:B'))['cursor'] == 0, 'isolated symbol switch');
    check((await engine.resume(8))['running'] == true, 'resume');
    check((await engine.pause())['running'] == false, 'pause');
    check((await engine.closeSession())['generation'] == 3, 'close session');
  } finally {
    await engine.dispose();
  }
  engine = await start();
  try {
    check((await open(engine))['generation'] == 1, 'child restart');
    check((await engine.seek(35))['cursor'] == 35, 'position recovery');
    final result = engine
        .seek(46)
        .then<void>((_) {}, onError: (Object _, StackTrace __) {});
    await engine.dispose();
    await result;
  } finally {
    await engine.dispose();
  }
  for (final (code, rejection) in ([
    (
      "import sys; sys.stdin.readline(); print('x' * (16*1024*1024 + 1))",
      'Replay response exceeds transport limit',
    ),
    (
      "import sys; sys.stdin.readline(); sys.stdout.write('{')",
      'Unterminated Replay response',
    ),
  ])) {
    final bad = await PineReplayProcess.start(
      executable: args[0],
      arguments: ['-c', code],
    );
    try {
      try {
        await open(bad);
        throw StateError('Malformed worker response accepted');
      } on FormatException catch (error) {
        check(error.message == rejection, 'wrong error for malformed frame');
      }
      try {
        await bad.seek(1);
        throw StateError('Malformed worker response left the process usable');
      } on StateError catch (error) {
        check(
          error.message == 'Replay process closed or queue full',
          'process still usable',
        );
      }
    } finally {
      await bad.dispose();
    }
  }
  final host = await Directory.systemTemp.createTemp('pine-replay-host-');
  final storage = '${host.path}/owner-only';
  try {
    final writer = await start(storage);
    Object? first;
    try {
      await open(writer);
      first = ((await writer.seek(35))['frame'] as Map)['scripts'];
      check(
        (await writer.persistCheckpoint())['checkpoint_bytes'] is int,
        'host enabled persistent storage',
      );
    } finally {
      await writer.dispose();
    }
    final reader = await start(storage);
    try {
      await open(reader);
      final frame = (await reader.seek(35))['frame'] as Map;
      check(
        frame['checkpoint_cursor'] == 35 && frame['processed_bars'] == 0,
        'fresh process restored exact disk checkpoint',
      );
      check(
        frame['scripts'].toString() == first.toString(),
        'durable frame parity',
      );
    } finally {
      await reader.dispose();
    }
  } finally {
    await host.delete(recursive: true);
  }
  stdout.writeln('Dart/Python causal Replay process: passed');
}
