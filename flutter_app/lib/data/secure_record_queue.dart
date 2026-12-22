/// Serializes operations on a record within the UI isolate. No retained
/// completed futures, retries or background writes after a failure.
abstract final class SecureRecordQueue {
  static final _pending = <String, Future<void>>{};

  static Future<T> run<T>(String key, Future<T> Function() action) {
    final previous = _pending[key];
    final result = Future<T>.microtask(() async {
      if (previous != null) await previous;
      return action();
    });
    late final Future<void> barrier;
    void finish() {
      if (identical(_pending[key], barrier)) _pending.remove(key);
    }

    barrier = result.then<void>((_) => finish(),
        onError: (Object _, StackTrace __) => finish());
    _pending[key] = barrier;
    return result;
  }
}
