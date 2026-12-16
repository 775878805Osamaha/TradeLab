// Offline integration; no market gateway, Android packaging or live orders.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'pine_models.dart';
import 'src/native_ffi.dart';

typedef _Boot = ({SendPort reply, String bridge, bool directJsonWire});
typedef _Task = ({SendPort reply, int address, PineRequest request});
typedef _Reply = ({PineResult? result, Object? error});

void _worker(_Boot setup) {
  final binding = Native(setup.bridge);
  final encoder = JsonUtf8Encoder();
  final inbox = ReceivePort();
  setup.reply.send(inbox.sendPort);
  inbox.listen((Object? message) {
    if (message == null) {
      inbox.close();
      return;
    }
    final task = message as _Task;
    try {
      final payload = setup.directJsonWire
          ? encoder.convert(task.request.wire())
          : Uint8List.fromList(utf8.encode(jsonEncode(task.request.wire())));
      if (payload.isEmpty || payload.length > maxFrame) {
        throw const PineDiagnostic(
          'validation',
          'Wire frame exceeds size limit',
        );
      }
      final work = (
        bridge: setup.bridge,
        jobAddress: task.address,
        input: payload,
      );
      final raw = setup.directJsonWire
          ? runJsonInWorker(work, cached: binding)
          : runInWorker(work, cached: binding);
      if (raw.status == tlCancelled) throw const PineCancelled();
      if (raw.status != tlOk || raw.output == null) {
        throw PineDiagnostic('transport', 'Native status ${raw.status}');
      }
      final result = PineResult.fromWire(
        setup.directJsonWire
            ? raw.output
            : jsonDecode(utf8.decode(raw.output! as Uint8List)),
        expectedMode: task.request.mode,
        expectedVersion: task.request.wireVersion,
      );
      task.reply.send((result: result, error: null));
    } catch (error) {
      task.reply.send((
        result: null,
        error: error is PineDiagnostic || error is PineCancelled
            ? error
            : const PineDiagnostic(
                'transport',
                'Invalid native response or worker failure',
              ),
      ));
    }
  });
}

final class _Worker {
  _Worker(this.inbox, this.exited);
  final SendPort inbox;
  final Future<void> exited;
  bool busy = false;
  bool alive = true;

  static Future<_Worker> start(String bridge, bool directJsonWire) async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final exited = exit.first.then<void>((_) {});
    try {
      await Isolate.spawn(
        _worker,
        (reply: ready.sendPort, bridge: bridge, directJsonWire: directJsonWire),
        onExit: exit.sendPort,
        debugName: 'tradelab-offline-pine',
      );
      final port = await Future.any<Object?>([ready.first, exited]);
      if (port is! SendPort) {
        throw const PineDiagnostic('transport', 'Worker exited before startup');
      }
      final worker = _Worker(port, exited);
      unawaited(exited.then((_) => worker.alive = false));
      return worker;
    } finally {
      ready.close();
    }
  }

  Future<PineResult> execute(PineRequest request, int address) async {
    if (!alive)
      throw const PineDiagnostic('transport', 'Worker is not available');
    final answer = ReceivePort();
    try {
      inbox.send((reply: answer.sendPort, address: address, request: request));
      final received = await Future.any<Object?>([answer.first, exited]);
      if (received == null) {
        throw const PineDiagnostic(
          'transport',
          'Worker exited before replying',
        );
      }
      final item = received as _Reply;
      if (item.error != null) throw item.error!;
      return item.result!;
    } finally {
      answer.close();
    }
  }

  Future<void> stop() async {
    if (alive) inbox.send(null);
    await exited;
  }
}

final class _Pending {
  _Pending(this.request);
  final PineRequest request;
  final Completer<PineResult> result = Completer<PineResult>();
  final Completer<void> drained = Completer<void>();
  Pointer<Job>? job;
  bool cancelled = false;
}

final class PineJob {
  PineJob._(this.result, this.cancel);
  final Future<PineResult> result;
  final void Function() cancel;
}

final class PineRuntimeService {
  PineRuntimeService._(this._native, this._workers, this.maxQueued);

  // Process-wide ABI initialization; isolate workers never finalize Python.
  // Real packaging must supply these paths from an app-owned install manifest,
  // not from the editor or a market response.
  static Future<PineRuntimeService> start({
    required String bridgePath,
    required String pythonHome,
    required String modulesPath,
    int workerCount = 2,
    int maxQueued = 4,
    bool directJsonWire = false,
  }) async {
    if (workerCount < 1 || workerCount > 4 || maxQueued < 0 || maxQueued > 8) {
      throw ArgumentError('Work pool limits exceeded');
    }
    if (!bridgePath.startsWith('/') || bridgePath.contains('\x00')) {
      throw ArgumentError('Absolute installed shared library path required');
    }
    await Isolate.run(
      () => Native(bridgePath).initialize(pythonHome, modulesPath),
    );
    final native = Native(bridgePath);
    final workers = <_Worker>[];
    try {
      for (var i = 0; i < workerCount; i++) {
        workers.add(await _Worker.start(bridgePath, directJsonWire));
      }
      return PineRuntimeService._(native, workers, maxQueued);
    } catch (_) {
      await Future.wait(workers.map((worker) => worker.stop()));
      rethrow;
    }
  }

  final Native _native;
  final List<_Worker> _workers;
  final int maxQueued;

  /// Number of installed execution slots, excluding the bounded queue.
  int get workerSlots => _workers.length;

  final Queue<_Pending> _queued = Queue<_Pending>();
  final Set<_Pending> _running = <_Pending>{};
  bool _closing = false;
  Future<void>? _shutdown;

  PineJob submit(PineRequest request) {
    if (_closing) throw StateError('Pine pool is closing');
    if (!_workers.any((worker) => worker.alive)) {
      throw StateError('No live Pine workers; restart the service');
    }
    if (_queued.length >= maxQueued &&
        !_workers.any((w) => w.alive && !w.busy)) {
      throw StateError('Pine pool is at capacity');
    }
    final task = _Pending(request);
    _queued.addLast(task);
    _dispatch();
    return PineJob._(task.result.future, () => _cancel(task));
  }

  void _cancel(_Pending task) {
    if (task.result.isCompleted || task.cancelled) return;
    task.cancelled = true;
    if (_queued.remove(task)) {
      task.result.completeError(const PineCancelled());
      task.drained.complete();
    } else {
      final job = task.job;
      if (job != null) _native.cancel(job);
    }
  }

  void _dispatch() {
    if (_closing) return;
    for (final worker in _workers) {
      if (_queued.isEmpty) return;
      if (!worker.alive || worker.busy) continue;
      final task = _queued.removeFirst();
      worker.busy = true;
      _running.add(task);
      unawaited(_execute(worker, task));
    }
    if (!_workers.any((worker) => worker.alive)) {
      while (_queued.isNotEmpty) {
        final task = _queued.removeFirst();
        task.result.completeError(
          const PineDiagnostic('transport', 'No live workers'),
        );
        task.drained.complete();
      }
    }
  }

  Future<void> _execute(_Worker worker, _Pending task) async {
    try {
      final job = _native.create();
      if (job == nullptr)
        throw const PineDiagnostic('transport', 'Native job allocation failed');
      task.job = job;
      if (task.cancelled) _native.cancel(job);
      final value = await worker.execute(task.request, job.address);
      // A cancelled generation must never publish even if it lost a native race.
      if (task.cancelled) throw const PineCancelled();
      task.result.complete(value);
    } catch (error, trace) {
      task.result.completeError(
        task.cancelled ? const PineCancelled() : error,
        trace,
      );
    } finally {
      final job = task.job;
      task.job = null;
      // Awaited worker reply/exited before releasing. A native run still live
      // after an unexpected isolate exit must not be freed under its caller.
      if (job != null && _native.running(job) == 0) _native.release(job);
      worker.busy = false;
      _running.remove(task);
      task.drained.complete();
      _dispatch();
    }
  }

  Future<void> close() => _shutdown ??= _close();

  Future<void> _close() async {
    _closing = true;
    for (final task in [..._queued, ..._running]) {
      _cancel(task);
    }
    await Future.wait(_running.map((task) => task.drained.future));
    await Future.wait(_workers.map((worker) => worker.stop()));
  }
}
