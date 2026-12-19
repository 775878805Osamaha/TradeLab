import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';

void main() {
  final python = Platform.environment['TRADELAB_PINE_TEST_PYTHON'];
  final skip = python == null || !Platform.isLinux;

  test('large ordered frame decodes and the worker stays reusable', () async {
    final worker = await PineReplayProcess.start(
      executable: python!,
      arguments: [
        '-u',
        '-c',
        '''
import json, sys
for line in sys.stdin:
  r=json.loads(line)
  c=r['cursor']
  print(json.dumps(dict(version=1, generation=0, ok=True, cursor=c,
                        payload='x'*200000 if c==1 else 'small')))
''',
      ],
    );
    try {
      final one = await worker.seek(1);
      expect(one['cursor'], 1);
      expect((one['payload']! as String).length, 200000);
      expect((await worker.seek(2))['payload'], 'small');
    } finally {
      await worker.dispose();
    }
  }, skip: skip);

  test(
    'large split UTF-8 replies fail closed and cannot shift the next seek',
    () async {
      final worker = await PineReplayProcess.start(
        executable: python!,
        arguments: [
          '-u',
          '-c',
          '''
import json, sys
for line in sys.stdin:
  request = json.loads(line)
  cursor = request['cursor']
  payload = 'x'*100000 + '\u0639'
  frame = json.dumps(dict(version=1, generation=0, ok=True, cursor=cursor,
                          payload=payload), ensure_ascii=False).encode()
  if cursor == 1:
    split = frame.index(bytes([0xd8])) + 1
    sys.stdout.buffer.write(frame[:split])
    sys.stdout.buffer.flush()
    sys.stdout.buffer.write(frame[split:] + b'\\n')
  else:
    bad = frame.replace(bytes([0xd8]), bytes([0xff]), 1)
    sys.stdout.buffer.write(bad + b'\\n' + frame + b'\\n')
  sys.stdout.buffer.flush()
''',
        ],
      );
      try {
        final good = await worker.seek(1);
        expect((good['payload']! as String).endsWith('ع'), isTrue);
        final failing = expectLater(worker.seek(2), throwsFormatException);
        final queued = expectLater(worker.seek(3), throwsStateError);
        await Future.wait([failing, queued]);
      } finally {
        await worker.dispose();
      }
    },
    skip: skip,
  );

  test(
    'cancellation escalates if the child ignores TERM with stdout open',
    () async {
      final worker = await PineReplayProcess.start(
        executable: python!,
        arguments: [
          '-u',
          '-c',
          '''
import json, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
for line in sys.stdin:
  r=json.loads(line)
  if r['cursor']==0:
    print(json.dumps(dict(version=1, generation=0, ok=True, cursor=0)))
  else:
    time.sleep(30)
''',
        ],
      );
      // The first real child response confirms the handler is installed.
      expect((await worker.seek(0))['ok'], true);
      final pending = worker.seek(1);
      final fenced = expectLater(pending, throwsA(isA<StateError>()));
      await worker.dispose().timeout(const Duration(seconds: 6));
      await fenced;
      await expectLater(worker.seek(2), throwsA(isA<StateError>()));
    },
    skip: skip,
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
