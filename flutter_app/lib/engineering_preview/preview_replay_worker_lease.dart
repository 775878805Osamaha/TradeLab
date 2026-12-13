import 'dart:async';

/// A temporary Replay worker belongs to its index job from acquisition through
/// audit. Cancellation starts retirement immediately; the returned future
/// never completes until the worker has actually retired.
Future<T> runPreviewReplayWorker<W extends Object, T>({
  required Future<W> Function(void Function() checkActive) acquire,
  required Future<T> Function(W, void Function() checkActive) use,
  required Future<void> Function(W) retire,
  Future<void>? cancelled,
}) async {
  W? current;
  Future<void>? retirement;
  var cancellationSeen = false;
  var finished = false;

  Future<void> release(W worker) =>
      retirement ??= Future<void>.sync(() => retire(worker));

  void checkActive() {
    if (cancellationSeen) throw StateError('Local index cancelled');
  }

  void onCancellation() {
    if (finished) return;
    cancellationSeen = true;
    final worker = current;
    if (worker != null) {
      // Attach an error observer now. The finally block also awaits the same
      // retirement, so failures surface to the caller without being orphaned.
      unawaited(
        release(worker)
            .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
      );
    }
  }

  if (cancelled != null) {
    unawaited(
      cancelled.then<void>(
        (_) => onCancellation(),
        onError: (Object _, StackTrace __) => onCancellation(),
      ),
    );
    // Observe a token completed before the operation was invoked.
    await Future<void>.value();
  }
  try {
    checkActive();
    final worker = await acquire(checkActive);
    current = worker;
    checkActive();
    final result = await use(worker, checkActive);
    checkActive();
    return result;
  } finally {
    try {
      final worker = current;
      if (worker != null) await release(worker);
      checkActive(); // Cancellation during retirement still suppresses output.
    } finally {
      current = null;
      finished = true;
    }
  }
}
