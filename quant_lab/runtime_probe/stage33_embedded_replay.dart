import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_embedded_replay.dart';
import '../../flutter_app/lib/pine_runtime/pine_replay_process.dart';

void check(bool value, String reason) {
  if (!value) throw StateError(reason);
}

Future<void> cancelled(Future<Object?> work) async {
  try {
    await work;
  } on StateError {
    return;
  }
  throw StateError('A cancelled frame escaped');
}

Future<void> main(List<String> args) async {
  final [bridge, pythonHome, modules, python] = args;
  final fields = {
    'symbol': 'SYNTH:PRIMARY',
    'timeframe': '1',
    'rows': [
      for (var i = 0; i < 70; i++)
        [i * 60000, (i + 1) * 60000, i + 1, i + 2, i, i + 1, 1, true],
    ],
  };
  final scripts = [
    {
      'key': 'unicode',
      'source': '//@version=6\nindicator("اختبار")\nplot(ta.sma(close, 2))',
      'inputs': <String, Object?>{},
      'statement_budget': 10000,
    },
    {
      'key': 'paper',
      'source':
          '// @description paper only\n//@version=6\n'
          'strategy("paper",process_orders_on_close=true)\n'
          'if bar_index==2\n    strategy.entry("L",strategy.long,qty=1)\n'
          'if bar_index==5\n    strategy.close("L")',
      'inputs': <String, Object?>{},
      'statement_budget': 10000,
    },
  ];
  Future<PineEmbeddedReplay> start() => PineEmbeddedReplay.start(
    bridgePath: bridge,
    pythonHome: pythonHome,
    modulesPath: modules,
  );

  final embedded = await start();
  final second = await start();
  final cli = await PineReplayProcess.start(
    executable: python,
    arguments: ['-m', 'runtime_probe.replay_worker'],
    environment: {'PYTHONPATH': modules, 'PYTHONDONTWRITEBYTECODE': '1'},
  );
  try {
    final open = await embedded.open(series: fields, scripts: scripts);
    check(open['ok'] == true && open['generation'] == 1, 'embedded open');
    check(
      (await cli.open(series: fields, scripts: scripts, stride: 16))['ok'] ==
          true,
      'CLI open',
    );
    for (final cursor in [0, 1, 32, 8, 64, 3, 35, 70, 0]) {
      final a = await embedded.seekFrame(cursor, 70);
      final b = await cli.seekFrame(cursor, 70);
      check(jsonEncode(a.frame) == jsonEncode(b.frame), 'frame parity');
      check(jsonEncode(a.drawings) == jsonEncode(b.drawings), 'drawing parity');
    }
    final closed = await second.seek(1);
    check(closed['ok'] == false && closed['generation'] == 0, 'isolated state');
    final independent = await second.open(
      series: {...fields, 'symbol': 'SYNTH:SECONDARY'},
      scripts: scripts,
    );
    check(
      independent['ok'] == true && independent['generation'] == 1,
      'second open',
    );
    final active = cancelled(second.seekFrame(69, 70));
    final queued = cancelled(second.seekFrame(1, 70));
    await Future<void>.delayed(Duration.zero);
    await second.dispose();
    await Future.wait([active, queued]);
    check(
      (await embedded.seekFrame(2, 70)).cursor == 2,
      'first still operational',
    );
    final rebuilt = await start();
    try {
      check(
        (await rebuilt.open(series: fields, scripts: scripts))['ok'] == true,
        'new transport',
      );
      final frame = await rebuilt.seekFrame(3, 70);
      check(frame.cursor == 3, 'fresh chronological frame');
    } finally {
      await rebuilt.dispose();
    }
    final timed = await PineEmbeddedReplay.start(
      bridgePath: bridge,
      pythonHome: pythonHome,
      modulesPath: modules,
      commandTimeout: const Duration(microseconds: 1),
    );
    try {
      try {
        await timed.open(series: fields, scripts: scripts);
        throw StateError('Deadline command published');
      } on TimeoutException {
        await cancelled(timed.seek(1));
      }
    } finally {
      await timed.dispose();
    }
    print(
      jsonEncode({
        'embedded_native_cli_parity': 9,
        'independent_sessions': true,
        'cancel_fence_and_reopen': true,
      }),
    );
  } finally {
    await cli.dispose();
    await embedded.dispose();
    await second.dispose();
  }
}
