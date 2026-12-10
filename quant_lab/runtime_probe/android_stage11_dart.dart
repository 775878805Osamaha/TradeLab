// Standalone Dart CLI for testing the existing local native wire protocol.
// No Flutter application imports and no package dependencies.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

const maxFrame = 16 * 1024 * 1024;
const tlOk = 0;
const tlCancelled = 2;

final class Job extends Opaque {}

final class Native {
  Native(String path) : bridge = DynamicLibrary.open(path);
  final DynamicLibrary bridge;
  late final _system = DynamicLibrary.open(
    Platform.isAndroid ? 'libc.so' : 'libc.so.6',
  );
  late final _alloc = _system
      .lookupFunction<
        Pointer<Void> Function(UintPtr),
        Pointer<Void> Function(int)
      >('malloc');
  late final free = _system
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');

  late final abi = bridge.lookupFunction<Uint32 Function(), int Function()>(
    'tl_runtime_abi',
  );
  late final init = bridge
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>),
        int Function(Pointer<Uint8>, Pointer<Uint8>)
      >('tl_runtime_init');
  late final create = bridge
      .lookupFunction<Pointer<Job> Function(), Pointer<Job> Function()>(
        'tl_job_new',
      );
  late final release = bridge
      .lookupFunction<Void Function(Pointer<Job>), void Function(Pointer<Job>)>(
        'tl_job_free',
      );
  late final cancel = bridge
      .lookupFunction<Int Function(Pointer<Job>), int Function(Pointer<Job>)>(
        'tl_job_cancel',
      );
  late final running = bridge
      .lookupFunction<Int Function(Pointer<Job>), int Function(Pointer<Job>)>(
        'tl_job_is_running',
      );
  late final run = bridge
      .lookupFunction<
        Int Function(
          Pointer<Job>,
          Pointer<Uint8>,
          UintPtr,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        ),
        int Function(
          Pointer<Job>,
          Pointer<Uint8>,
          int,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        )
      >('tl_job_run');

  Pointer<Void> allocate(int count) {
    final p = _alloc(count);
    if (p == nullptr) throw StateError('native allocation failed');
    return p;
  }

  Pointer<Uint8> path(String value) {
    if (!value.startsWith('/') || value.contains('\x00')) {
      throw ArgumentError('absolute trusted installation paths required');
    }
    final bytes = utf8.encode(value);
    final p = allocate(bytes.length + 1).cast<Uint8>();
    p.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    return p;
  }

  void initialize(String home, String modules) {
    if (abi() != 1) throw StateError('unexpected ABI');
    final h = path(home);
    try {
      final m = path(modules);
      try {
        final code = init(h, m);
        if (code != tlOk)
          throw StateError('runtime initialization failed: $code');
      } finally {
        free(m.cast<Void>());
      }
    } finally {
      free(h.cast<Void>());
    }
  }
}

typedef Work = ({String bridge, int jobAddress, Uint8List input});
typedef Result = ({int status, Uint8List? output});

Result runInWorker(Work work) {
  final lib = Native(work.bridge);
  final input = lib.allocate(work.input.length).cast<Uint8>();
  Pointer<Pointer<Uint8>> out = nullptr;
  Pointer<UintPtr> count = nullptr;
  try {
    out = lib.allocate(sizeOf<Pointer<Uint8>>()).cast<Pointer<Uint8>>();
    count = lib.allocate(sizeOf<UintPtr>()).cast<UintPtr>();
    input.asTypedList(work.input.length).setAll(0, work.input);
    final code = lib.run(
      Pointer<Job>.fromAddress(work.jobAddress),
      input,
      work.input.length,
      out,
      count,
    );
    final n = count.value;
    if (code != tlOk) {
      if (out.value != nullptr || n != 0) {
        throw StateError('failed job exposed a private output buffer');
      }
      return (status: code, output: null);
    }
    if (out.value == nullptr || n <= 0 || n > maxFrame) {
      throw StateError('invalid native response');
    }
    // Must copy before returning. The caller frees the job after worker completion.
    return (status: code, output: Uint8List.fromList(out.value.asTypedList(n)));
  } finally {
    if (count != nullptr) lib.free(count.cast<Void>());
    if (out != nullptr) lib.free(out.cast<Void>());
    lib.free(input.cast<Void>());
  }
}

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
