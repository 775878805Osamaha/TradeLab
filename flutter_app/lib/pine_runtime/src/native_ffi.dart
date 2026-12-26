// Shared, offline-only C ABI v1 binding. The host owns installation paths.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

const maxFrame = 16 * 1024 * 1024;
const tlOk = 0;
const tlCancelled = 2;
const tlReplayNativeImport = 5;
const tlReplayPrivateDirectory = 6;
const tlReplayStore = 7;
const tlReplayDispatch = 8;

final class Job extends Opaque {}

final class ReplaySession extends Opaque {}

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
  late final int Function(Pointer<Job>)? processed =
      bridge.providesSymbol('tl_job_processed')
          ? bridge.lookupFunction<Uint32 Function(Pointer<Job>),
              int Function(Pointer<Job>)>('tl_job_processed')
          : null;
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

  // Lazily loaded so older bridges still work in the original workspace.
  late final replayCreate = bridge
      .lookupFunction<
        Pointer<ReplaySession> Function(),
        Pointer<ReplaySession> Function()
      >('tl_replay_new');
  late final replayRelease = bridge
      .lookupFunction<
        Void Function(Pointer<ReplaySession>),
        void Function(Pointer<ReplaySession>)
      >('tl_replay_free');
  late final replayRun = bridge
      .lookupFunction<
        Int Function(
          Pointer<ReplaySession>,
          Pointer<Job>,
          Pointer<Uint8>,
          UintPtr,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        ),
        int Function(
          Pointer<ReplaySession>,
          Pointer<Job>,
          Pointer<Uint8>,
          int,
          Pointer<Pointer<Uint8>>,
          Pointer<UintPtr>,
        )
      >('tl_replay_run');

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

typedef Work = ({String bridge, int jobAddress, List<int> input});
typedef Result = ({int status, Uint8List? output});

Result runInWorker(Work work, {Native? cached}) =>
    _consumeOutput(work, Uint8List.fromList, cached: cached);

/// Parses directly from the bounded native view while the worker owns the
/// job. [jsonDecode] creates regular Dart values, not a native byte view. The
/// owner may release the native job after its worker reply as before.
({int status, Object? output}) runJsonInWorker(Work work, {Native? cached}) =>
    _consumeOutput(
      work,
      (bytes) => jsonDecode(utf8.decode(bytes)),
      cached: cached,
    );

({int status, Object? output}) runReplayJson(int address, Work work) =>
    _consumeOutput(
      work,
      (bytes) => jsonDecode(utf8.decode(bytes)),
      replayAddress: address,
    );

({int status, T? output}) _consumeOutput<T>(
  Work work,
  T Function(Uint8List bytes) materialize, {
  Native? cached,
  int? replayAddress,
}) {
  final lib = cached ?? Native(work.bridge);
  final input = lib.allocate(work.input.length).cast<Uint8>();
  Pointer<Pointer<Uint8>> out = nullptr;
  Pointer<UintPtr> count = nullptr;
  try {
    out = lib.allocate(sizeOf<Pointer<Uint8>>()).cast<Pointer<Uint8>>();
    count = lib.allocate(sizeOf<UintPtr>()).cast<UintPtr>();
    input.asTypedList(work.input.length).setAll(0, work.input);
    final job = Pointer<Job>.fromAddress(work.jobAddress);
    final code = replayAddress == null
        ? lib.run(job, input, work.input.length, out, count)
        : lib.replayRun(
            Pointer<ReplaySession>.fromAddress(replayAddress),
            job,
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
    // No backing native memory escapes this synchronous consumption.
    return (status: code, output: materialize(out.value.asTypedList(n)));
  } finally {
    if (count != nullptr) lib.free(count.cast<Void>());
    if (out != nullptr) lib.free(out.cast<Void>());
    lib.free(input.cast<Void>());
  }
}
