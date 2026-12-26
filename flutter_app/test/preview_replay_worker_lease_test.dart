import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview_replay_worker_lease.dart';

void main() {
  test('completed token never acquires a worker', () async {
    await expectLater(
      runPreviewReplayWorker<Object, int>(
        cancelled: Future<void>.value(),
        acquire: (_) => throw TestFailure('worker was created after cancel'),
        use: (_, __) => throw TestFailure('worker was used after cancel'),
        retire: (_) => throw TestFailure('never acquired a worker'),
      ),
      throwsStateError,
    );
  });

  test(
    'cancellation during acquisition retires the result without opening it',
    () async {
      final cancel = Completer<void>();
      final acquiring = Completer<void>();
      final acquired = Completer<Object>();
      final closed = Completer<void>();
      final closing = Completer<void>();
      final worker = Object();
      var retireCount = 0;
      final run = runPreviewReplayWorker<Object, int>(
        cancelled: cancel.future,
        acquire: (_) {
          acquiring.complete();
          return acquired.future;
        },
        use: (_, __) => throw TestFailure('opened a late worker'),
        retire: (value) {
          expect(value, same(worker));
          retireCount++;
          closing.complete();
          return closed.future;
        },
      );
      var settled = false;
      final verify = expectLater(
        run.whenComplete(() => settled = true),
        throwsStateError,
      );
      await acquiring.future;
      cancel.complete();
      acquired.complete(worker);
      await closing.future;
      expect(settled, isFalse, reason: 'native disposal must be awaited');
      closed.complete();
      await verify;
      expect(retireCount, 1);
    },
  );

  test(
    'in-flight open is interrupted, no build follows and close runs once',
    () async {
      final cancel = Completer<void>();
      final opened = Completer<void>();
      final openFinished = Completer<void>();
      var starts = 0;
      var retireCount = 0;
      final run = runPreviewReplayWorker<Object, int>(
        cancelled: cancel.future,
        acquire: (_) async => Object(),
        use: (_, checkActive) async {
          opened.complete();
          await openFinished.future;
          checkActive();
          starts++;
          return 42;
        },
        retire: (_) async {
          retireCount++;
          openFinished.complete();
        },
      );
      final verify = expectLater(run, throwsStateError);
      await opened.future;
      cancel.complete();
      await verify;
      expect(starts, 0);
      expect(retireCount, 1);
    },
  );

  test(
    'cancel during retirement suppresses already completed audit data',
    () async {
      final cancel = Completer<void>();
      final closing = Completer<void>();
      final closed = Completer<void>();
      final run = runPreviewReplayWorker<Object, int>(
        cancelled: cancel.future,
        acquire: (_) async => Object(),
        use: (_, __) async => 42,
        retire: (_) {
          closing.complete();
          return closed.future;
        },
      );
      final verify = expectLater(run, throwsStateError);
      await closing.future;
      cancel.complete();
      closed.complete();
      await verify;
    },
  );

  test(
    'cleanup is awaited on success and late cancellation does not repeat it',
    () async {
      final cancel = Completer<void>();
      var retireCount = 0;
      final value = await runPreviewReplayWorker<Object, int>(
        cancelled: cancel.future,
        acquire: (_) async => Object(),
        use: (_, __) async => 42,
        retire: (_) async {
          retireCount++;
        },
      );
      expect(value, 42);
      expect(retireCount, 1);
      cancel.complete();
      await Future<void>.value();
      expect(retireCount, 1);
    },
  );
}
