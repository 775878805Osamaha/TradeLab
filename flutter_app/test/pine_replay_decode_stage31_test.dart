import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';
import 'package:tradelab_flutter/pine_runtime/src/replay_decode.dart';

void main() {
  test(
    'cancel active decode, await actual exit, then accept a fresh result',
    () async {
      final bytes = Uint8List.fromList(
        utf8.encode('[${'123456789,'.padRight(14000000, '123456789,')}0]'),
      );
      final active = ReplayDecodeOperation(bytes);
      final noResult = expectLater(active.result, throwsStateError);
      try {
        expect(await active.started, isTrue);
        active.cancel();
        await noResult;
        await active.terminated.timeout(const Duration(seconds: 3));
      } finally {
        active.cancel();
        await active.terminated;
      }

      final replacement = ReplayDecodeOperation(
        Uint8List.fromList(utf8.encode('{"next":true}')),
      );
      expect((await replacement.result).envelope, {'next': true});
      await replacement.terminated;
    },
  );

  test('cancel before worker startup, then reap the paused worker', () async {
    final operation = ReplayDecodeOperation(
      Uint8List.fromList(utf8.encode('[]')),
    );
    final noResult = expectLater(operation.result, throwsStateError);
    operation.cancel();
    expect(await operation.started, isFalse);
    await noResult;
    await operation.terminated.timeout(const Duration(seconds: 3));
  });

  final python = Platform.environment['TRADELAB_PINE_TEST_PYTHON'];
  test(
    'process prepares immutable payload and remains usable for the next seek',
    () async {
      final process = await _pythonWorker(python!);
      try {
        final frame = await process.seekFrame(1, 9);
        final list = frame.frame['plot']! as List<Object?>;
        expect(list, hasLength(80000));
        expect(() => list[0] = [0], throwsUnsupportedError);
        expect(() => (list[0] as List<Object?>)[0] = 0, throwsUnsupportedError);
        expect((await process.seekFrame(2, 9)).cursor, 2);
        await expectLater(process.seekFrame(3, 9), throwsFormatException);
        await expectLater(process.seekFrame(4, 9), throwsStateError);
      } finally {
        await process.dispose();
      }
    },
    skip: python == null || !Platform.isLinux,
  );

  test(
    'replaced market binding fences stale prepared frame and coalesces seeks',
    () async {
      final initial = _PreparedWorker();
      final newest = _PreparedWorker();
      final published = <int>[];
      final newVisible = Completer<void>();
      late final PineReplayPlayback playback;
      playback = PineReplayPlayback(
        onChanged: () {
          final cursor = playback.frame?.cursor;
          if (cursor != null) published.add(cursor);
          if (cursor == 8 && !newVisible.isCompleted) newVisible.complete();
        },
      );
      try {
        playback.setBinding(
          PineReplayPlaybackBinding(
            symbol: 'BTC',
            timeframe: '5m',
            length: 9,
            openWorker: () async => initial,
          ),
        );
        playback.seek(1);
        await initial.firstSeek.future;
        playback.setBinding(
          PineReplayPlaybackBinding(
            symbol: 'ETH',
            timeframe: '15m',
            length: 9,
            openWorker: () async => newest,
          ),
        );
        for (var target = 3; target <= 8; target++) {
          playback.seek(target);
        }
        expect(playback.frame, isNull);
        expect(initial.retired, isTrue);
        initial.finish();
        await newest.firstSeek.future;
        newest.finish();
        await newVisible.future.timeout(const Duration(seconds: 3));
        expect(initial.seeks, [1]);
        expect(newest.seeks, [8]);
        expect(published, everyElement(8));
      } finally {
        playback.dispose();
      }
    },
  );
}

Future<PineReplayProcess> _pythonWorker(String python) =>
    PineReplayProcess.start(
      executable: python,
      arguments: [
        '-u',
        '-c',
        '''
import json, sys
for line in sys.stdin:
    cursor = json.loads(line)['cursor']
    actual = cursor + (1 if cursor == 3 else 0)
    values = [['ع']] * (80000 if cursor != 2 else 1)
    print(json.dumps(dict(version=1, generation=0, ok=True, cursor=actual,
        length=9, frame=dict(cursor=actual, plot=values), drawings={})))
''',
      ],
    );

final class _PreparedWorker
    implements PineReplayPlaybackWorker, PineReplayPreparedFrameWorker {
  bool retired = false;
  final seeks = <int>[];
  final firstSeek = Completer<void>();
  final _result = Completer<PineReplayPlaybackFrame>();

  void finish() {
    final cursor = seeks.single;
    _result.complete(
      PineReplayPlaybackFrame.fromReply(cursor, 9, {
        'ok': true,
        'cursor': cursor,
        'length': 9,
        'frame': {'cursor': cursor},
        'drawings': <String, Object?>{},
      }),
    );
  }

  @override
  Future<PineReplayPlaybackFrame> seekFrame(int cursor, int length) {
    seeks.add(cursor);
    firstSeek.complete();
    return _result.future;
  }

  @override
  Future<Map<String, Object?>> seek(int cursor) =>
      throw UnsupportedError('Expected prepared frame lane');

  @override
  Future<void> dispose() async => retired = true;
}
