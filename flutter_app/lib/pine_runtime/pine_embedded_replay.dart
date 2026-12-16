import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'pine_embedded_index_report.dart';
import 'pine_replay_playback.dart';
import 'src/native_ffi.dart';
import 'src/native_backtest_control.dart';
import 'src/replay_decode.dart';

typedef _ReplayRequest = ({
  String bridge,
  int replay,
  int job,
  int generation,
  String command,
  Map<String, Object?> fields,
  ReplayFrameTarget? target,
});

int _startWorker((String, String, String) paths) {
  final (bridge, home, modules) = paths;
  final native = Native(bridge);
  native.initialize(home, modules);
  final replay = native.replayCreate();
  if (replay == nullptr) throw StateError('Embedded Replay unavailable');
  return replay.address;
}

void _closeWorker((String, int) session) =>
    Native(session.$1)
        .replayRelease(Pointer<ReplaySession>.fromAddress(session.$2));

ReplayDecodeResult _execute(_ReplayRequest request) {
  final payload = JsonUtf8Encoder().convert({
    'version': 1,
    'command': request.command,
    'generation': request.generation,
    ...request.fields,
  });
  if (payload.isEmpty || payload.length > maxFrame) {
    throw const FormatException('Embedded Replay request exceeds wire limit');
  }
  final raw = runReplayJson(request.replay, (
    bridge: request.bridge,
    jobAddress: request.job,
    input: payload,
  ));
  if (raw.status == tlCancelled) throw StateError('Embedded Replay cancelled');
  final nativeStage = switch (raw.status) {
    tlReplayNativeImport => PineReplayFailureStage.replayNativeImport,
    tlReplayPrivateDirectory => PineReplayFailureStage.replayDirectory,
    tlReplayStore => PineReplayFailureStage.replayStore,
    tlReplayDispatch => PineReplayFailureStage.replayDispatch,
    _ => null,
  };
  if (nativeStage != null) throw PineReplayPlaybackFailure(nativeStage);
  if (raw.status != tlOk || raw.output is! Map<String, Object?>) {
    throw StateError('Embedded Replay worker failed');
  }
  final envelope = raw.output! as Map<String, Object?>;
  final target = request.target;
  PineReplayPlaybackFrame? frame;
  if (target != null && envelope['ok'] == true) {
    frame = PineReplayPlaybackFrame.fromOwnedJsonReply(
      target.cursor,
      target.length,
      envelope,
    );
    envelope.remove('frame');
    envelope.remove('drawings');
  }
  return (envelope: envelope, frame: frame);
}

Future<ReplayDecodeResult> _runWorker(_ReplayRequest request) =>
    Isolate.run(() => _execute(request), debugName: 'TradeLab Embedded Replay');

enum PineEmbeddedBacktestPhase {
  queued,
  cancelQueued,
  running,
  complete,
  cancelled,
  deadline,
  failed,
}

typedef PineEmbeddedBacktestState = ({
  PineEmbeddedBacktestPhase phase,
  NativeBacktestPauseState pause,
  int confirmedProgress,
});

/// A single lifetime-bound Linux-host operation, not a session-wide switch.
final class PineEmbeddedControlledBacktest {
  PineEmbeddedControlledBacktest._(this._owner, this.result);
  final NativeControlledBacktest _owner;
  final Future<Map<String, Object?>> result;
  final _changes = StreamController<PineEmbeddedBacktestState>.broadcast();
  PineEmbeddedBacktestState _state = (
    phase: PineEmbeddedBacktestPhase.queued,
    pause: NativeBacktestPauseState.unavailable,
    confirmedProgress: 0,
  );

  /// Each subscription starts at its exact retained snapshot, then follows
  /// subsequent changes. Reattaching never replays old events or restarts work.
  late final Stream<PineEmbeddedBacktestState> changes =
      Stream<PineEmbeddedBacktestState>.multi((controller) {
        // Install the subscription and enqueue its seed in the same owner
        // turn. The internal broadcast is asynchronous, so no intervening
        // event can beat the seed or be missed between the two actions.
        final subscription = _changes.stream.listen(
          controller.add,
          onDone: controller.close,
        );
        controller.onCancel = subscription.cancel;
        controller.add(_state);
      }, isBroadcast: true);
  PineEmbeddedBacktestState get state => _state;
  NativeBacktestPauseState get pauseState => _owner.pauseState;
  NativeBacktestTerminal? get terminal => _owner.terminal;

  bool requestPause(bool paused) {
    if (!_owner.requestPause(paused)) return false;
    _observe();
    return true;
  }

  bool _cancelledByOwner = false;

  bool cancel() {
    if (_state.phase == PineEmbeddedBacktestPhase.queued) {
      _publish((
        phase: PineEmbeddedBacktestPhase.cancelQueued,
        pause: NativeBacktestPauseState.unavailable,
        confirmedProgress: 0,
      ));
      return true;
    }
    if (!_owner.cancel()) return false;
    _cancelledByOwner = true;
    _observe();
    return true;
  }

  void _publish(PineEmbeddedBacktestState next) {
    if (_changes.isClosed || _state == next) return;
    _state = next;
    _changes.add(next);
  }

  void _observe() {
    final count = _owner.processed;
    _publish((
      phase: PineEmbeddedBacktestPhase.running,
      pause: _owner.pauseState,
      confirmedProgress: count > _state.confirmedProgress
          ? count
          : _state.confirmedProgress,
    ));
  }

  void _retired(PineEmbeddedBacktestPhase phase) {
    _publish((
      phase: phase,
      pause: NativeBacktestPauseState.unavailable,
      confirmedProgress: _state.confirmedProgress,
    ));
    // A paused subscriber must never delay the native owner or the FIFO.
    unawaited(_changes.close());
  }
}

/// The offline Engineering Preview's in-process Replay transport.
/// No socket, executable spawn, caller-provided path, or app-level crash isolation.
/// A native crash terminates the preview process, not a disposable child.
final class PineEmbeddedReplay
    implements PineReplayPlaybackWorker, PineReplayPreparedFrameWorker {
  PineEmbeddedReplay._(this._bridge, this._replay, this.commandTimeout)
    : _native = Native(_bridge);

  static Future<PineEmbeddedReplay> start({
    required String bridgePath,
    required String pythonHome,
    required String modulesPath,
    Duration commandTimeout = const Duration(seconds: 15),
  }) async {
    if (commandTimeout <= Duration.zero ||
        commandTimeout > const Duration(seconds: 45)) {
      throw ArgumentError('Embedded Replay command deadline out of bounds');
    }
    final paths = (bridgePath, pythonHome, modulesPath);
    final address = await Isolate.run(() => _startWorker(paths));
    return PineEmbeddedReplay._(bridgePath, address, commandTimeout);
  }

  final String _bridge;
  int _replay;
  final Native _native;
  final Duration commandTimeout;
  bool _closed = false;
  bool _faulted = false;
  bool _onlyControlledBacktests = true;
  int _generation = 0;
  int _queued = 0;
  Future<void> _tail = Future.value();
  Future<void>? _shutdown;
  Pointer<Job>? _active;
  NativeControlledBacktest? _activeControlled;

  /// This scope accepts app-owned immutable input, not user-supplied paths.
  Future<Map<String, Object?>> open({
    required Map<String, Object?> series,
    required List<Map<String, Object?>> scripts,
    int stride = 16,
    int checkpoints = 4,
  }) async {
    final rows = series['rows'];
    // Preview only: independent from (and never expands) the engine limits.
    if (rows is! List || rows.isEmpty || rows.length > pineEmbeddedMaxRows) {
      throw const FormatException(
        'Embedded Preview supports 1–4096 chart rows',
      );
    }
    return (await _submit('open', {
      'series': series,
      'scripts': scripts,
      'stride': stride,
      'checkpoints': checkpoints,
    })).reply;
  }

  /// Requires an explicitly authorized checkpoint store in the signed host.
  Future<Map<String, Object?>> prepareIndex(List<int> targets) async {
    if (targets.isEmpty || targets.length > pineEmbeddedMaxIndexTargets) {
      throw ArgumentError('Preview index selection is outside the lab bound');
    }
    return (await _submit('prepare_index', {
      'targets': List<int>.of(targets),
    })).reply;
  }

  Future<Map<String, Object?>> verifyIndex() async =>
      (await _submit('verify_index', const {})).reply;

  /// Local Android public Spot pricing only. This cannot open a trusted
  /// strategy archive or admit an editor/provider request URL.
  Future<Map<String, Object?>> publicHistoryWindow(
    Map<String, Object?> scope,
  ) async => (await _submit('public_history_window', {'scope': scope})).reply;

  /// The signed host selects any authenticated archive. No rows or file paths
  /// are allowed in these operations. Neither creates a chart Replay session.
  Future<Map<String, Object?>> deepBacktestCoverage(
    Map<String, Object?> series,
  ) async => (await _submit('deep_backtest_coverage', {'scope': series})).reply;

  Future<Map<String, Object?>> deepBacktestPreflight(
    Map<String, Object?> series,
    Map<String, Object?> selection,
  ) async => (await _submit('deep_backtest_preflight', {
    'scope': series,
    'selection': selection,
  })).reply;

  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    void Function(int)? onProcessed,
  }) async => (await _submit('deep_backtest_run', {
    'scope': series,
    'source': source,
    'inputs': inputs,
  }, onProcessed: onProcessed)).reply;

  /// Explicit host-only path. Null means the optional symbols are absent.
  /// Uses the existing queue/deadline and never changes the regular run path.
  PineEmbeddedControlledBacktest? startControlledDeepBacktest(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    void Function(int)? onProcessed,
  }) {
    final owner = NativeControlledBacktest(_bridge, replayAddress: _replay);
    if (!owner.supported) return null;
    if (_closed || _faulted || _queued >= 8 || _generation != 0) {
      throw StateError(
        'Controlled backtest requires an available isolated worker',
      );
    }
    final input = JsonUtf8Encoder().convert({
      'version': 1,
      'command': 'deep_backtest_run',
      'generation': _generation,
      'scope': series,
      'source': source,
      'inputs': inputs,
    });
    if (input.isEmpty || input.length > maxFrame) {
      throw const FormatException('Embedded Replay request exceeds wire limit');
    }
    _queued++;
    late final PineEmbeddedControlledBacktest operation;
    var terminalPhase = PineEmbeddedBacktestPhase.failed;
    final pending = _tail.then((_) async {
      if (operation.state.phase == PineEmbeddedBacktestPhase.cancelQueued ||
          _closed) {
        terminalPhase = PineEmbeddedBacktestPhase.cancelled;
        await owner.close();
        throw StateError('Controlled backtest cancelled before dispatch');
      }
      if (_faulted || _generation != 0) {
        await owner.close();
        throw StateError(
          'Controlled backtest requires an available isolated worker',
        );
      }
      _activeControlled = owner;
      operation._observe();
      var expired = false;
      int? nativeStatus;
      var progressFailed = false;
      var latest = 0;
      final deadline = Timer(commandTimeout, () {
        expired = true;
        owner.cancel();
      });
      final poll = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (_closed || expired || progressFailed) return;
        operation._observe();
        final processed = operation.state.confirmedProgress;
        if (onProcessed == null || processed <= latest) return;
        try {
          onProcessed(processed);
          latest = processed;
        } on Object {
          progressFailed = true;
          owner.cancel();
        }
      });
      try {
        final result = await owner.run(input, dispatchReplayAddress: _replay);
        nativeStatus = result.status;
        if (expired && !_closed) {
          throw TimeoutException(
            'Embedded Replay deadline exceeded',
            commandTimeout,
          );
        }
        if (_closed || progressFailed || result.status != tlOk) {
          throw StateError('Controlled backtest did not publish a reply');
        }
        final reply = result.output;
        if (reply is! Map<String, Object?> ||
            reply['version'] != 1 ||
            reply['ok'] is! bool ||
            reply['generation'] != _generation) {
          throw const FormatException('Unexpected Embedded Replay response');
        }
        terminalPhase = switch (owner.terminal) {
          NativeBacktestTerminal.completed =>
            PineEmbeddedBacktestPhase.complete,
          NativeBacktestTerminal.deadline => PineEmbeddedBacktestPhase.deadline,
          _ => PineEmbeddedBacktestPhase.failed,
        };
        return Map<String, Object?>.unmodifiable(reply);
      } on Object {
        poll.cancel();
        deadline.cancel();
        terminalPhase = switch ((expired, progressFailed, owner.terminal)) {
          (true, _, _) => PineEmbeddedBacktestPhase.deadline,
          (false, false, NativeBacktestTerminal.cancelled) =>
            PineEmbeddedBacktestPhase.cancelled,
          _ => PineEmbeddedBacktestPhase.failed,
        };
        _faulted = true;
        if (!_closed &&
            !expired &&
            !progressFailed &&
            _onlyControlledBacktests &&
            operation._cancelledByOwner &&
            nativeStatus == tlCancelled) {
          try {
            await _replaceCancelledSession();
          } on Object {
            // Preserve the cancellation. A failed rotation leaves the
            // transport faulted and every subsequent submission blocked.
          }
        }
        rethrow;
      } finally {
        poll.cancel();
        deadline.cancel();
        await owner.close();
        _activeControlled = null;
      }
    });
    final retired = pending.whenComplete(
      () => operation._retired(terminalPhase),
    );
    _tail = retired.then<void>(
      (_) => _queued--,
      onError: (Object _, StackTrace __) => _queued--,
    );
    return operation = PineEmbeddedControlledBacktest._(owner, retired);
  }

  Future<Map<String, Object?>> deepReplayReopenCapability(
    Map<String, Object?> series, String archiveSha256,
  ) async => (await _submit('deep_replay_reopen_capability', {
    'scope': series, 'archive_sha256': archiveSha256,
  })).reply;

  Future<Map<String, Object?>> deepReplayReopenLatest(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
  }) async => (await _submit('deep_replay_reopen_latest', {
    'scope': series, 'source': source, 'inputs': inputs, 'persist': false,
    'archive_sha256': archiveSha256,
  })).reply;

  Future<Map<String, Object?>> deepReplayCheckpointCapability(
    Map<String, Object?> series, String archiveSha256,
  ) async => (await _submit('deep_replay_checkpoint_capability', {
    'scope': series, 'archive_sha256': archiveSha256,
  })).reply;

  Future<Map<String, Object?>> deepReplayConfirmCheckpoint(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
    required String frameSha256,
  }) async => (await _submit('deep_replay_confirm_checkpoint', {
    'scope': series, 'source': source, 'inputs': inputs, 'persist': true,
    'archive_sha256': archiveSha256, 'frame_sha256': frameSha256,
  })).reply;

  Future<Map<String, Object?>> deepReplaySeek(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
  }) async => (await _submit('deep_replay_seek', {
    'scope': series,
    'source': source,
    'inputs': inputs,
    'persist': persist,
  })).reply;

  Future<Map<String, Object?>> deepReplayStep(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
    required String direction,
    required String archiveSha256,
  }) async => (await _submit('deep_replay_step', {
    'scope': series,
    'source': source,
    'inputs': inputs,
    'persist': persist,
    'direction': direction,
    'archive_sha256': archiveSha256,
  })).reply;

  @override
  Future<Map<String, Object?>> seek(int cursor) async =>
      (await _submit('seek', {'cursor': cursor})).reply;

  @override
  Future<PineReplayPlaybackFrame> seekFrame(int cursor, int length) async {
    final value = await _submit(
      'seek',
      {'cursor': cursor},
      target: (cursor: cursor, length: length),
    );
    final frame = value.frame;
    if (frame == null) throw StateError('Embedded Replay seek rejected');
    return frame;
  }

  Future<({Map<String, Object?> reply, PineReplayPlaybackFrame? frame})>
  _submit(
    String command,
    Map<String, Object?> fields, {
    ReplayFrameTarget? target,
    void Function(int)? onProcessed,
  }) {
    if (_closed || _faulted || _queued >= 8) {
      return Future.error(StateError('Embedded Replay closed or queue full'));
    }
    _queued++;
    final pending = _tail.then((_) async {
      if (_closed || _faulted) throw StateError('Embedded Replay closed');
      final job = _native.create();
      if (job == nullptr) throw StateError('Embedded Replay job unavailable');
      // Once any regular operation has been dispatched, this handle can
      // carry state unrelated to the Linux controlled-job lifecycle.
      _onlyControlledBacktests = false;
      _active = job;
      var expired = false;
      var progressFailed = false;
      var lastProgress = 0;
      final progressRead = onProcessed == null ? null : _native.processed;
      final progressTimer = progressRead == null
          ? null
          : Timer.periodic(const Duration(milliseconds: 150), (_) {
              if (_closed || expired || progressFailed) return;
              final count = progressRead(job);
              if (count <= lastProgress) return;
              try {
                onProcessed!(count);
                lastProgress = count;
              } on Object {
                progressFailed = true;
                _native.cancel(job);
              }
            });
      final deadline = Timer(commandTimeout, () {
        expired = true;
        _native.cancel(job);
      });
      try {
        final decoded = await _runWorker((
          bridge: _bridge,
          replay: _replay,
          job: job.address,
          generation: _generation,
          command: command,
          fields: fields,
          target: target,
        ));
        if (_closed) throw StateError('Embedded Replay closed');
        if (progressFailed)
          throw StateError('Embedded history progress rejected');
        if (expired) {
          throw TimeoutException(
            'Embedded Replay deadline exceeded',
            commandTimeout,
          );
        }
        final reply = decoded.envelope;
        if (reply is! Map<String, Object?> ||
            reply['version'] != 1 ||
            reply['ok'] is! bool ||
            reply['generation'] !=
                _generation +
                    (command == 'open' && reply['ok'] == true ? 1 : 0)) {
          throw const FormatException('Unexpected Embedded Replay response');
        }
        _generation = reply['generation'] as int;
        return (
          reply: Map<String, Object?>.unmodifiable(reply),
          frame: decoded.frame,
        );
      } on Object {
        // A cancelled or malformed in-flight command may have touched the
        // interpreter. Never reuse a transport after such a failure.
        _faulted = true;
        if (expired && !_closed) {
          throw TimeoutException(
            'Embedded Replay deadline exceeded',
            commandTimeout,
          );
        }
        rethrow;
      } finally {
        progressTimer?.cancel();
        deadline.cancel();
        _active = null;
        // Isolate.run's reply or error comes after the native call unwinds.
        _native.release(job);
      }
    });
    _tail = pending.then<void>(
      (_) => _queued--,
      onError: (Object _, StackTrace __) => _queued--,
    );
    return pending;
  }

  Future<void> _replaceCancelledSession() async {
    // TL_CANCELLED proves no response publication, not reusable transport
    // state. Retire the previous handle before any queued job can dispatch.
    final retired = (_bridge, _replay);
    _replay = 0;
    await Isolate.run(() => _closeWorker(retired));
    if (_closed) return;
    final next = _native.replayCreate();
    if (next == nullptr) return; // The original cancellation stays a failure.
    _replay = next.address;
    _faulted = false;
  }

  @override
  Future<void> dispose() => _shutdown ??= _dispose();

  Future<void> _dispose() async {
    _closed = true;
    final job = _active;
    if (job != null) _native.cancel(job);
    _activeControlled?.cancel();
    await _tail;
    final session = (_bridge, _replay);
    if (session.$2 != 0) await Isolate.run(() => _closeWorker(session));
  }
}
