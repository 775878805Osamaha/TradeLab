// Offline Dart-only probe; no Flutter/Gradle/APK dependency.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'android_stage11_dart.dart' as v1;

typedef Startup = ({SendPort reply});
typedef Request = ({v1.Work work, SendPort reply});
typedef Answer = ({v1.Result? result, String? error});

void workerMain(Startup boot) {
  final inbox = ReceivePort();
  boot.reply.send(inbox.sendPort);
  inbox.listen((message) {
    if (message == null) {
      inbox.close();
      return;
    }
    final request = message as Request;
    try {
      request.reply.send((result: v1.runInWorker(request.work), error: null));
    } catch (e) {
      request.reply.send((result: null, error: e.toString()));
    }
  });
}

final class Worker {
  Worker._(this.inbox, this.exited) {
    unawaited(
      exited.then((_) {
        _closed = true;
        final pending = _pending;
        if (pending != null && !pending.isCompleted) {
          pending.completeError(StateError('worker exited during request'));
        }
      }),
    );
  }
  final SendPort inbox;
  final Future<void> exited;
  bool _closed = false;
  Completer<Answer>? _pending;

  static Future<Worker> spawn() async {
    final boot = ReceivePort();
    final exit = ReceivePort();
    final exited = exit.first.then<void>((_) {});
    try {
      await Isolate.spawn(workerMain, (
        reply: boot.sendPort,
      ), onExit: exit.sendPort);
      final port = await Future.any<Object?>([boot.first, exited]);
      if (port is! SendPort) throw StateError('worker exited before startup');
      return Worker._(port, exited);
    } catch (_) {
      exit.close();
      rethrow;
    } finally {
      boot.close();
    }
  }

  Future<v1.Result> submit(v1.Work request) async {
    if (_closed) throw StateError('worker is closed');
    if (_pending != null)
      throw StateError('worker already has an admitted job');
    final answer = ReceivePort();
    final pending = Completer<Answer>();
    _pending = pending;
    final listener = answer.listen((message) {
      if (!pending.isCompleted) pending.complete(message as Answer);
    });
    try {
      inbox.send((work: request, reply: answer.sendPort));
      final result = await pending.future;
      if (result.result == null) throw StateError(result.error!);
      return result.result!;
    } finally {
      _pending = null;
      answer.close();
      await listener.cancel();
    }
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      inbox.send(null);
    }
    await exited;
  }
}

Future<v1.Result> submit(
  Worker worker,
  v1.Native lib,
  String bridge,
  Uint8List bytes, {
  bool cancel = false,
}) async {
  if (bytes.isEmpty || bytes.length > v1.maxFrame) {
    throw ArgumentError('invalid input length');
  }
  final job = lib.create();
  if (job == nullptr) throw StateError('cannot allocate native job');
  try {
    final future = worker.submit((
      bridge: bridge,
      jobAddress: job.address,
      input: bytes,
    ));
    if (cancel) {
      var finished = false;
      final drained = future.then<void>(
        (_) => finished = true,
        onError: (Object _, StackTrace _) => finished = true,
      );
      try {
        final watch = Stopwatch()..start();
        while (!finished && watch.elapsed < const Duration(seconds: 10)) {
          if (lib.running(job) != 0 && lib.cancel(job) == v1.tlOk) {
            return await future;
          }
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        lib.cancel(job);
        throw StateError('did not observe a cancellable running job');
      } finally {
        // Never release a handle while the worker could still access it.
        await drained;
      }
    }
    return await future;
  } finally {
    lib.release(job);
  }
}

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'Usage: dart android_stage13_dart_pool.dart BRIDGE HOME MODULES VECTORS',
    );
    exitCode = 2;
    return;
  }
  final [bridge, home, modules, vectors] = args;
  final native = v1.Native(bridge);
  final init = Stopwatch()..start();
  native.initialize(home, modules);
  init.stop();
  final names = [
    'historical',
    'replay',
    'realtime',
    'compile_error',
    'recovery',
  ];
  final frames = await Future.wait(
    names.map((name) => v1.loadFrame(vectors, name)),
  );
  final slow = await v1.loadFrame(vectors, 'cancel_inflight');
  final workerStart = Stopwatch()..start();
  final a = await Worker.spawn();
  try {
    final b = await Worker.spawn();
    workerStart.stop();
    try {
      final elapsed = Stopwatch()..start();
      // Cancel A while B processes unrelated work. Reuse A after cancellation.
      final parallel = await Future.wait([
        submit(a, native, bridge, slow, cancel: true),
        submit(b, native, bridge, frames.first),
      ]);
      if (parallel.first.status != v1.tlCancelled ||
          parallel.first.output != null) {
        throw StateError('in-flight cancellation exposed output');
      }
      final results = [
        parallel[1],
        ...await Future.wait([
          submit(a, native, bridge, frames[1]),
          submit(b, native, bridge, frames[2]),
        ]),
        await submit(a, native, bridge, frames[3]),
        await submit(a, native, bridge, frames[4]),
      ];
      elapsed.stop();
      for (final result in results) {
        if (result.status != v1.tlOk || result.output == null) {
          throw StateError('transport failed: ${result.status}');
        }
        stdout.writeln(utf8.decode(result.output!));
      }
      stderr.writeln(
        jsonEncode({
          'python_init_us': init.elapsedMicroseconds,
          'two_workers_us': workerStart.elapsedMicroseconds,
          'jobs_us': elapsed.elapsedMicroseconds,
          'ffi': 'persistent_two_isolates',
          'cancelled_isolated': true,
        }),
      );
    } finally {
      await b.close();
    }
  } finally {
    await a.close();
  }
}
