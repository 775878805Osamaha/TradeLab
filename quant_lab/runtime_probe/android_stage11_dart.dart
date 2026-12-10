// Standalone Dart CLI for testing the existing local native wire protocol.
// No Flutter application imports and no package dependencies.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../flutter_app/lib/pine_runtime/src/native_ffi.dart';
export '../../flutter_app/lib/pine_runtime/src/native_ffi.dart';

Future<Result> startWorker(Work request) =>
    Isolate.run(() => runInWorker(request));

Future<Result> submit(
  Native lib,
  String bridge,
  Uint8List bytes, {
  bool cancelBeforeRun = false,
  bool cancelWhileRunning = false,
}) async {
  if (bytes.isEmpty || bytes.length > maxFrame) {
    throw ArgumentError('request exceeds transport bounds');
  }
  final job = lib.create();
  if (job == nullptr) throw StateError('job allocation failed');
  Future<void>? finished;
  try {
    if (cancelBeforeRun && lib.cancel(job) != tlOk) {
      throw StateError('pre-run cancellation failed');
    }
    final worker = startWorker((
      bridge: bridge,
      jobAddress: job.address,
      input: bytes,
    ));
    var done = false;
    finished = worker.then<void>(
      (_) => done = true,
      onError: (Object _, StackTrace _) => done = true,
    );
    if (cancelWhileRunning) {
      final watch = Stopwatch()..start();
      var observed = false;
      while (!done && watch.elapsed < const Duration(seconds: 5)) {
        if (lib.running(job) != 0) {
          observed = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      if (!observed || lib.cancel(job) != tlOk) {
        lib.cancel(job);
        throw StateError('in-flight cancellation was not observed');
      }
    }
    return await worker;
  } finally {
    // The await is necessary even when cancellation setup fails.
    // Completion is also the end of use of this address by the worker.
    if (finished != null) await finished;
    lib.release(job);
  }
}

Future<Uint8List> loadFrame(String dir, String name) async {
  final f = File('$dir/$name.json');
  if (await f.length() > maxFrame)
    throw StateError('fixture exceeds frame bound');
  return f.readAsBytes();
}

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'usage: dart android_stage11_dart.dart BRIDGE PYTHON_HOME MODULES VECTORS',
    );
    exitCode = 2;
    return;
  }
  final [bridge, home, modules, vectors] = args;
  final lib = Native(bridge);
  lib.initialize(home, modules);
  final names = [
    'historical',
    'replay',
    'realtime',
    'compile_error',
    'recovery',
  ];
  final frames = await Future.wait(
    names.map((name) => loadFrame(vectors, name)),
  );
  if ((await submit(lib, bridge, frames.first, cancelBeforeRun: true)).status !=
      tlCancelled) {
    throw StateError('cancelled job was not rejected');
  }
  if ((await submit(
        lib,
        bridge,
        await loadFrame(vectors, 'cancel_inflight'),
        cancelWhileRunning: true,
      )).status !=
      tlCancelled) {
    throw StateError('in-flight cancellation exposed a result');
  }
  // Starts three independent worker isolates; the native interpreter retains
  // responsibility for its own locking. No claim of concurrent Python bytecode.
  final first = await Future.wait(
    frames.take(3).map((frame) => submit(lib, bridge, frame)),
  );
  final failed = await submit(lib, bridge, frames[3]);
  final recovered = await submit(lib, bridge, frames[4]);
  for (final row in [...first, failed, recovered]) {
    if (row.status != tlOk || row.output == null) {
      throw StateError('native transport failed: ${row.status}');
    }
    stdout.writeln(utf8.decode(row.output!));
  }
}
