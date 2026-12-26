// Optional Linux host experiment. No Android or Flutter dependencies.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'native_ffi.dart';

enum NativeBacktestPauseState {
  unavailable,
  running,
  pauseRequested,
  paused,
  resumeRequested,
}

enum NativeBacktestTerminal {
  completed,
  cancelled,
  deadline,
  failed,
  closedWithoutRun,
}

/// One owned native job, never attachable to a caller-supplied job pointer.
/// The caller owns [replayAddress] and must keep it alive until [run] settles.
final class NativeControlledBacktest {
  NativeControlledBacktest(String bridge, {required this.replayAddress})
    : _path = bridge,
      _native = Native(bridge);

  final String _path;
  final Native _native;
  final int replayAddress;
  Pointer<Job>? _active;
  bool _started = false, _cancelled = false, _closed = false;
  NativeBacktestTerminal? _terminal;
  Future<({int status, Object? output})>? _execution;
  Future<void>? _closing;

  /// Retained without any native pointer after the isolate has returned.
  NativeBacktestTerminal? get terminal => _terminal;

  bool get supported =>
      Platform.isLinux &&
      !Platform.isAndroid &&
      _native.bridge.providesSymbol('tl_job_backtest_control_token') &&
      _native.bridge.providesSymbol('tl_job_set_backtest_paused') &&
      _native.bridge.providesSymbol('tl_job_backtest_pause_state');

  late final _token = _native.bridge
      .lookupFunction<
        Uint64 Function(Pointer<Job>),
        int Function(Pointer<Job>)
      >('tl_job_backtest_control_token');

  late final _state = _native.bridge
      .lookupFunction<
        Int Function(Pointer<Job>, Uint64),
        int Function(Pointer<Job>, int)
      >('tl_job_backtest_pause_state');

  late final _setPaused = _native.bridge
      .lookupFunction<
        Int Function(Pointer<Job>, Uint64, Int),
        int Function(Pointer<Job>, int, int)
      >('tl_job_set_backtest_paused');

  NativeBacktestPauseState get pauseState {
    final job = _active;
    if (!supported || job == null || _cancelled) {
      return NativeBacktestPauseState.unavailable;
    }
    final token = _token(job);
    if (token == 0) return NativeBacktestPauseState.unavailable;
    final value = _state(job, token);
    return value >= 0 && value < NativeBacktestPauseState.values.length
        ? NativeBacktestPauseState.values[value]
        : NativeBacktestPauseState.unavailable;
  }

  int get processed {
    final job = _active;
    return job == null || _cancelled ? 0 : (_native.processed?.call(job) ?? 0);
  }

  /// An accepted request is not a paused acknowledgement; inspect [pauseState].
  bool requestPause(bool paused) {
    final job = _active;
    if (!supported || job == null || _cancelled) return false;
    final token = _token(job);
    return token != 0 && _setPaused(job, token, paused ? 1 : 0) == tlOk;
  }

  bool cancel() {
    final job = _active;
    if (job == null || _cancelled) return false;
    _cancelled = true;
    return _native.cancel(job) == tlOk;
  }

  /// Cancel and join before the host frees the replay session. Repeated
  /// closes share the same retirement; they cannot replace the terminal reason.
  Future<void> close() {
    if (_closing case final closing?) return closing;
    _closed = true;
    final execution = _execution;
    if (execution == null) {
      _terminal = NativeBacktestTerminal.closedWithoutRun;
      return _closing = Future<void>.value();
    }
    cancel();
    return _closing = execution.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
  }

  /// A FIFO host can resolve its still-owned replacement handle at dispatch.
  Future<({int status, Object? output})> run(
    List<int> input, {
    int? dispatchReplayAddress,
  }) {
    final address = dispatchReplayAddress ?? replayAddress;
    if (_closed || _started || address == 0) {
      throw StateError('backtest requires a new owned job and a replay handle');
    }
    final snapshot = List<int>.unmodifiable(input);
    _started = true;
    return _execution = _execute(snapshot, address);
  }

  Future<({int status, Object? output})> _execute(
    List<int> snapshot,
    int address,
  ) async {
    final job = _native.create();
    if (job == nullptr) {
      _terminal = NativeBacktestTerminal.failed;
      throw StateError('native job allocation failed');
    }
    _active = job;
    final work = (bridge: _path, jobAddress: job.address, input: snapshot);
    try {
      final result = await Isolate.run(() => runReplayJson(address, work));
      final payload = result.output;
      final error = payload is Map ? payload['error'] : null;
      _terminal = switch ((result.status, payload, error)) {
        (tlCancelled, null, _) => NativeBacktestTerminal.cancelled,
        (tlOk, {'ok': true, 'receipt': Map()}, _) =>
          NativeBacktestTerminal.completed,
        (tlOk, {'ok': false}, {'type': 'BacktestDeadline'})
            when payload is Map && !payload.containsKey('receipt') =>
          NativeBacktestTerminal.deadline,
        _ => NativeBacktestTerminal.failed,
      };
      return result;
    } catch (_) {
      _terminal = NativeBacktestTerminal.failed;
      rethrow;
    } finally {
      // Control and retirement share one Dart owner isolate. The FFI call
      // has unwound, and no later invocation can dereference this job.
      _active = null;
      _native.release(job);
    }
  }
}
