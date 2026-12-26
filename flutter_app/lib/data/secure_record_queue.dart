import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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

  static Future<void> replace(FlutterSecureStorage storage, String key,
      String? observed, String next, bool Function() active) =>
      run(key, () async {
        final current = await storage.read(key: key);
        if (!active() || current != observed) {
          throw StateError('Reopen the changed record');
        }
        if (current != next) await storage.write(key: key, value: next);
      });
}
