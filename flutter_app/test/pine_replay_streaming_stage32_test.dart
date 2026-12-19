import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';
import 'package:tradelab_flutter/pine_runtime/src/replay_decode.dart';

void main() {
  test('UTF-8 and JSON token survive split transfer chunks', () async {
    final text =
        '{"v":"${'x' * (65535 - '{"v":"'.length)}ع\\n🇾🇪","n":-1.25e+5}';
    final bytes = Uint8List.fromList(utf8.encode(text));
    expect(bytes[65535], 0xd8);
    expect(bytes[65536], 0xb9);
    final operation = ReplayDecodeOperation.fromChunks([
      Uint8List.sublistView(bytes, 0, 129),
      Uint8List.sublistView(bytes, 129, 65536),
      Uint8List.sublistView(bytes, 65536),
    ]);
    try {
      expect((await operation.result).envelope, jsonDecode(text));
    } finally {
      operation.cancel();
      await operation.terminated;
    }
  });

  final python = Platform.environment['TRADELAB_PINE_TEST_PYTHON'];
  final skip = python == null || !Platform.isLinux;
  test(
    'over-limit partial response retires child and rejects queued seek',
    () async {
      final child = await _start(python!, '''
import sys, time
next(sys.stdin)
block = b'x' * (64 * 1024)
for _ in range(257):
    sys.stdout.buffer.write(block)
    sys.stdout.buffer.flush()
time.sleep(60)
''');
      try {
        final first = expectLater(
          child.seek(1),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'reason',
              'Replay response exceeds transport limit',
            ),
          ),
        );
        final queued = expectLater(child.seek(2), throwsStateError);
        await Future.wait([first, queued]);
      } finally {
        await child.dispose();
      }
    },
    skip: skip,
  );

  test(
    'actual child exit mid-frame does not publish; fresh process recovers',
    () async {
      final torn = await _start(python!, '''
import sys
next(sys.stdin)
sys.stdout.buffer.write(b'{"data":"' + b'x'*1048576)
sys.stdout.buffer.flush()
sys.exit(3)
''');
      await expectLater(torn.seek(1), throwsFormatException);
      await torn.dispose();
      final fresh = await _start(python, '''
import json, sys
r = json.loads(next(sys.stdin))
cursor = r['cursor']
print(json.dumps(dict(version=1, generation=0, ok=True, length=9, cursor=cursor,
                      frame={'cursor': cursor, 'data': 'x' * 150000}, drawings={})))
''');
      try {
        final frame = await fresh.seekFrame(1, 9);
        expect(frame.cursor, 1);
        expect((frame.frame['data'] as String).length, 150000);
      } finally {
        await fresh.dispose();
      }
    },
    skip: skip,
  );
}

Future<PineReplayProcess> _start(String python, String snippet) =>
    PineReplayProcess.start(
      executable: python,
      arguments: ['-u', '-c', snippet],
      commandTimeout: const Duration(seconds: 5),
    );
