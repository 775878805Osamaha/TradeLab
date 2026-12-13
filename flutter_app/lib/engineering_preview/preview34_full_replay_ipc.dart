import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';

/// Safe, fixed diagnostic vocabulary. Never convert a platform error or a
/// worker response to text: only these public stage codes can reach the pane.
enum PreviewReplayStage {
  availability,
  channelClosed,
  appIdentity,
  androidApi,
  androidAbi,
  packagedJni,
  serviceManifest,
  workerAdmission,
  workerPipes,
  runtimeInstall,
  serviceBind,
  workerBootstrap,
  workerStart,
  workerPayload,
  workerDirectory,
  workerDirectoryPath,
  workerDirectoryCreate,
  workerDirectoryOwner,
  workerDirectoryPermissions,
  nativeLibrary,
  pythonConfig,
  pythonInit,
  pythonImport,
  workerWorkspace,
  protocol,
  sessionOpen,
  indexPrepare,
  indexAudit,
  seek,
  cancelled,
  otherOperation,
  workerTransport;

  static PreviewReplayStage? androidPreflightFailure(Object? value) =>
      switch (value) {
        'ready' => null,
        'channel_closed' => channelClosed,
        'app_identity' => appIdentity,
        'android_api' => androidApi,
        'android_abi' => androidAbi,
        'packaged_jni' => packagedJni,
        'service_manifest' => serviceManifest,
        _ => availability,
      };

  static PreviewReplayStage fromAndroid(Object? details) => switch (details) {
        'worker_admission' => workerAdmission,
        'worker_pipes' => workerPipes,
        'runtime_install' => runtimeInstall,
        'service_bind' => serviceBind,
        'worker_bootstrap' => workerBootstrap,
        'worker_start' => workerStart,
        'worker_payload' => workerPayload,
        'worker_directory' => workerDirectory,
        'worker_directory_path' => workerDirectoryPath,
        'worker_directory_create' => workerDirectoryCreate,
        'worker_directory_owner' => workerDirectoryOwner,
        'worker_directory_permissions' => workerDirectoryPermissions,
        'native_library' => nativeLibrary,
        'python_config' => pythonConfig,
        'python_init' => pythonInit,
        'python_import' => pythonImport,
        'worker_workspace' => workerWorkspace,
        _ => _fallbackStartup(details),
      };

  static PreviewReplayStage _fallbackStartup(Object? details) {
    final preflight = androidPreflightFailure(details);
    // A launch error may repeat an earlier gate failure after preflight
    // reported ready. Never interpret an error detail as launch success.
    return preflight == null || preflight == availability
        ? workerBootstrap
        : preflight;
  }

  static PreviewReplayStage rejectedRequest(
      PreviewReplayStage operation, Object? wireError) {
    return wireError == 'cancelled' &&
            (operation == indexPrepare ||
                operation == indexAudit ||
                operation == seek)
        ? cancelled
        : operation;
  }

  static PreviewReplayStage forOperation(String op) => switch (op) {
        'open' => sessionOpen,
        'prepare' => indexPrepare,
        'audit' => indexAudit,
        'seek' => seek,
        _ => otherOperation,
      };
}

final class PreviewReplayFailure implements Exception {
  const PreviewReplayFailure(this.stage);

  final PreviewReplayStage stage;

  @override
  String toString() => 'PreviewReplayFailure(${stage.name})';
}

/// Status and source of one process-local Android measurement, without PID or
/// substituting RSS for PSS.
enum PreviewReplayPssStatus {
  debugPss,
  memoryInfo,
  rateLimited,
  unavailable,
  timeout,
  retired,
  invalidResult,
}

final class PreviewReplayPssSample {
  const PreviewReplayPssSample(this.status) : kib = null;
  const PreviewReplayPssSample._measured(this.status, this.kib);

  static const maxKib = 16 * 1024 * 1024;
  final PreviewReplayPssStatus status;
  final int? kib;

  static PreviewReplayPssSample decode(Object? value) {
    const invalid = PreviewReplayPssSample(
      PreviewReplayPssStatus.invalidResult,
    );
    if (value is! Map) return invalid;
    final status = switch (value['status']) {
      'debugPss' => PreviewReplayPssStatus.debugPss,
      'memoryInfo' => PreviewReplayPssStatus.memoryInfo,
      'rateLimited' => PreviewReplayPssStatus.rateLimited,
      'unavailable' => PreviewReplayPssStatus.unavailable,
      'timeout' => PreviewReplayPssStatus.timeout,
      'retired' => PreviewReplayPssStatus.retired,
      'invalidResult' => PreviewReplayPssStatus.invalidResult,
      _ => null,
    };
    if (status == null) return invalid;
    if (status == PreviewReplayPssStatus.debugPss ||
        status == PreviewReplayPssStatus.memoryInfo) {
      final kib = value['kib'];
      return value.length == 2 && kib is int && kib > 0 && kib <= maxKib
          ? PreviewReplayPssSample._measured(status, kib)
          : invalid;
    }
    return value.length == 1 ? PreviewReplayPssSample(status) : invalid;
  }
}

/// Synthetic only. No runtime paths, strategy bytes, or keys are accepted
/// from a chart widget. The Android channel is opt-in at compile time.
final class PreviewFullReplayClient {
  PreviewFullReplayClient._(this._wire) {
    _output =
        _wire.output.listen(_consume, onError: (_) => _fail(), onDone: _fail);
  }

  static const python = String.fromEnvironment('TRADELAB_SYNTH_REPLAY_PYTHON');
  static const root =
      String.fromEnvironment('TRADELAB_SYNTH_REPLAY_QUANT_ROOT');
  static const _state = String.fromEnvironment('TRADELAB_SYNTH_REPLAY_STATE');
  static const _android = bool.fromEnvironment('TRADELAB_SYNTH_REPLAY_ANDROID');
  static bool get enabled =>
      !kIsWeb &&
      ((Platform.isLinux && python.startsWith('/') && root.startsWith('/')) ||
          (Platform.isAndroid && _android));

  static Future<PreviewFullReplayClient> launch() async {
    if (!enabled) throw StateError('Synthetic Replay is not configured');
    if (Platform.isAndroid) {
      return PreviewFullReplayClient._(await _AndroidReplayWire.launch());
    }
    if (_state.isNotEmpty && !_state.startsWith('/')) {
      throw const FormatException('Invalid fixed Replay state path');
    }
    return PreviewFullReplayClient._(_ProcessReplayWire(await Process.start(
      python,
      [
        '-B',
        '-E',
        '-s',
        '-m',
        'replay_lab.full_context_ipc',
        if (_state.isNotEmpty) ...['--state-dir', _state]
      ],
      workingDirectory: root,
      includeParentEnvironment: false,
      environment: const {'LC_ALL': 'C.UTF-8'},
    )));
  }

  final _ReplayWire _wire;
  late final StreamSubscription<List<int>> _output;
  final _pending = <int, _Request>{};
  final _line = <int>[];
  var _serial = 0;
  var _dead = false;
  String? _session;
  final _closed = Completer<void>();
  Future<void> get closed => _closed.future;
  bool get isClosed => _dead;
  bool canBookmark = false;
  bool rejectedBookmark = false;
  int? bookmarkedCursor;
  Future<void>? _disposing;
  Future<void> _writes = Future.value();

  PreviewReplayStage? failureStage;

  void _fail([PreviewReplayStage stage = PreviewReplayStage.workerTransport]) {
    if (_dead) return;
    _dead = true;
    failureStage = stage;
    for (final request in _pending.values) {
      request.response.completeError(PreviewReplayFailure(stage));
    }
    _pending.clear();
    _closed.complete();
    _wire.abort();
  }

  void _consume(List<int> chunk) {
    if (_dead) return;
    try {
      for (final b in chunk) {
        if (b != 10) {
          if (_line.length >= 32768) throw const FormatException('IPC line');
          _line.add(b);
          continue;
        }
        final reply = jsonDecode(utf8.decode(_line));
        _line.clear();
        if (reply is! Map<String, dynamic> || reply['id'] is! int) {
          throw const FormatException('IPC envelope');
        }
        final id = reply['id'] as int;
        final request = _pending[id];
        if (request == null) throw const FormatException('Unknown IPC request');
        if (reply['event'] == 'progress' && request.progress != null) {
          final saved = reply['saved'];
          if (saved is! int ||
              saved < request.saved ||
              saved > 638 ||
              reply['requested'] != 638) {
            throw const FormatException('Index progress');
          }
          request.saved = saved;
          request.progress!(saved);
          continue;
        }
        if (reply['ok'] is! bool) throw const FormatException('IPC status');
        if (reply['ok'] == true && reply['result'] is! Map<String, dynamic>) {
          throw const FormatException('IPC result');
        }
        _pending.remove(id);
        if (reply['ok'] == true) {
          request.response.complete(reply['result'] as Map<String, dynamic>);
        } else {
          request.response.completeError(PreviewReplayFailure(
              PreviewReplayStage.rejectedRequest(
                  request.stage, reply['error'])));
        }
      }
    } on Object {
      _fail(PreviewReplayStage.protocol);
    }
  }

  (int, Future<Map<String, dynamic>>) _send(
    String op, {
    Map<String, Object> args = const {},
    void Function(int)? progress,
  }) {
    if (_dead || _pending.length >= 2 || (op != 'open' && _session == null)) {
      throw StateError('Synthetic Replay is unavailable');
    }
    final id = ++_serial;
    final record = _Request(progress, PreviewReplayStage.forOperation(op));
    _pending[id] = record;
    try {
      final line = jsonEncode({
        'id': id,
        'op': op,
        if (op != 'open') 'session': _session,
        ...args,
      });
      _writes = _writes.then((_) async {
        if (!_dead) await _wire.send(line);
      }).catchError((Object _) => _fail());
    } on Object {
      _fail();
    }
    final future = record.response.future.timeout(const Duration(minutes: 8),
        onTimeout: () {
      _fail();
      throw const FormatException('Replay IPC timeout');
    });
    return (id, future);
  }

  Future<void> open() async {
    if (_session != null) throw StateError('Session already opened');
    final data = await _send('open').$2;
    final session = data['session'];
    if (session is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(session) ||
        data['rows'] != 11481 ||
        data['anchors'] != 638) {
      _fail(PreviewReplayStage.sessionOpen);
      throw const PreviewReplayFailure(PreviewReplayStage.sessionOpen);
    }
    final bookmark = data['bookmark'];
    if (bookmark is! Map<String, dynamic>) {
      _fail(PreviewReplayStage.sessionOpen);
      throw const PreviewReplayFailure(PreviewReplayStage.sessionOpen);
    }
    final status = bookmark['status'];
    final cursor = bookmark['cursor'];
    if (!const {'disabled', 'empty', 'available', 'rejected'}
            .contains(status) ||
        (status == 'available'
            ? cursor is! int || cursor < 0 || cursor > 11481
            : cursor != null)) {
      _fail(PreviewReplayStage.sessionOpen);
      throw const PreviewReplayFailure(PreviewReplayStage.sessionOpen);
    }
    _session = session;
    canBookmark = status != 'disabled';
    rejectedBookmark = status == 'rejected';
    bookmarkedCursor = cursor as int?;
  }

  (int, Future<int>) prepare(void Function(int) progress) {
    final request = _send('prepare', progress: progress);
    return (
      request.$1,
      request.$2.then((value) {
        if (value['saved'] != 638 || value['requested'] != 638) {
          throw const PreviewReplayFailure(PreviewReplayStage.indexPrepare);
        }
        return 638;
      })
    );
  }

  (int, Future<void>) audit() {
    final request = _send('audit');
    return (
      request.$1,
      request.$2.then<void>((data) {
        if (data['checked'] != 638 ||
            data['rejected'] != 0 ||
            data['complete'] != true) {
          throw const PreviewReplayFailure(PreviewReplayStage.indexAudit);
        }
      })
    );
  }

  Future<void> verify() async => await audit().$2;

  (int, Future<PreviewFullReplayFrame>) seek(int cursor) {
    RangeError.checkValueInInterval(cursor, 0, 11481);
    final request = _send('seek', args: {'cursor': cursor});
    return (
      request.$1,
      request.$2.then((data) => PreviewFullReplayFrame.decode(data, cursor))
    );
  }

  Future<void> cancel(int target) async {
    final result = await _send('cancel', args: {'target': target}).$2;
    if (result['target'] != target || result['target'] is! int) {
      _fail(PreviewReplayStage.protocol);
      throw const PreviewReplayFailure(PreviewReplayStage.protocol);
    }
  }

  Future<void> remember(int cursor) async {
    if (!canBookmark) return;
    final result = await _send('remember', args: {'cursor': cursor}).$2;
    if (result['cursor'] != cursor) {
      throw const FormatException('Unconfirmed bookmark');
    }
    bookmarkedCursor = cursor;
    rejectedBookmark = false;
  }

  bool get canSampleWorkerPss => _wire is _AndroidReplayWire && !_dead;

  /// An explicit one-shot read of the dedicated Android worker only; no
  /// sampling starts automatically or during a normal Replay operation.
  Future<PreviewReplayPssSample> sampleWorkerPss() async {
    final wire = _wire;
    return wire is _AndroidReplayWire && !_dead
        ? wire.samplePss()
        : const PreviewReplayPssSample(PreviewReplayPssStatus.retired);
  }

  bool _transportCloseAcknowledged = false;

  /// A completed transport close, not the best-effort dispose return.
  bool get transportCloseAcknowledged => _transportCloseAcknowledged;

  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    try {
      if (!_dead && _pending.isEmpty && _session != null) {
        await _send('close').$2.timeout(const Duration(seconds: 2));
      }
    } on Object {
      // Closing the transport still terminates an unresponsive worker.
    } finally {
      try {
        await _wire.close().timeout(const Duration(seconds: 2));
        _transportCloseAcknowledged = true;
      } on Object {
        _wire.abort();
      } finally {
        await _output.cancel();
        _fail();
      }
    }
  }
}

abstract interface class _ReplayWire {
  Stream<List<int>> get output;
  Future<void> send(String line);
  Future<void> close();
  void abort();
}

final class _ProcessReplayWire implements _ReplayWire {
  _ProcessReplayWire(this.process) {
    process.stderr.drain<void>().ignore();
    process.stdin.done.ignore();
  }
  final Process process;
  @override
  Stream<List<int>> get output => process.stdout;
  @override
  Future<void> send(String line) async => process.stdin.writeln(line);
  @override
  Future<void> close() async {
    process.stdin.close().ignore();
    await process.exitCode;
  }

  @override
  void abort() => process.kill(ProcessSignal.sigkill);
}

final class _AndroidReplayWire implements _ReplayWire {
  _AndroidReplayWire(this.generation);
  static const _channel = MethodChannel('tradelab.preview.fullReplay');
  final String generation;
  bool _closed = false;
  Future<void>? _closing;

  static Future<_AndroidReplayWire> launch() async {
    final Object? preflight;
    try {
      preflight = await _channel
          .invokeMethod<Object>('preflight')
          .timeout(const Duration(seconds: 2));
    } on Object {
      throw const PreviewReplayFailure(PreviewReplayStage.availability);
    }
    final stage = PreviewReplayStage.androidPreflightFailure(preflight);
    if (stage != null) throw PreviewReplayFailure(stage);
    final String? generation;
    try {
      generation = await _channel
          .invokeMethod<String>('launch')
          .timeout(const Duration(seconds: 18));
    } on PlatformException catch (error) {
      throw PreviewReplayFailure(PreviewReplayStage.fromAndroid(error.details));
    } on Object {
      throw const PreviewReplayFailure(PreviewReplayStage.workerBootstrap);
    }
    if (generation == null ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(generation)) {
      throw const PreviewReplayFailure(PreviewReplayStage.protocol);
    }
    return _AndroidReplayWire(generation);
  }

  @override
  Stream<List<int>> get output async* {
    while (!_closed) {
      final line = await _channel.invokeMethod<String>('receive', generation);
      if (line == null || _closed) return;
      if (line.isEmpty ||
          line.length > 32768 ||
          line.contains('\n') ||
          line.contains('\r') ||
          line.codeUnits.any((point) => point > 127)) {
        throw const FormatException('Invalid bounded Android Replay line');
      }
      yield utf8.encode('$line\n');
    }
  }

  @override
  Future<void> send(String line) => _channel
      .invokeMethod<void>('send', {'generation': generation, 'line': line});

  Future<PreviewReplayPssSample> samplePss() async {
    const retired = PreviewReplayPssSample(PreviewReplayPssStatus.retired);
    if (_closed) return retired;
    try {
      final value = await _channel
          .invokeMethod<Object>('sampleWorkerPss', generation)
          .timeout(const Duration(seconds: 2));
      return _closed ? retired : PreviewReplayPssSample.decode(value);
    } on TimeoutException {
      return _closed
          ? retired
          : const PreviewReplayPssSample(PreviewReplayPssStatus.timeout);
    } on Object {
      return _closed
          ? retired
          : const PreviewReplayPssSample(PreviewReplayPssStatus.unavailable);
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    await _channel.invokeMethod<void>('close', generation);
  }

  @override
  void abort() => close().ignore();
}

final class _Request {
  _Request(this.progress, this.stage);
  final void Function(int)? progress;
  final PreviewReplayStage stage;
  int saved = 0;
  final response = Completer<Map<String, dynamic>>();
}

final class PreviewFullReplayFrame {
  const PreviewFullReplayFrame._(
    this.cursor,
    this.candles,
    this.plot,
    this.rejectedAnchors,
    this.restoredFromDisk,
  );
  final int cursor;
  final List<PineChartCandle> candles;
  final double? plot;
  final int rejectedAnchors;

  /// The synthetic worker reported an authenticated persisted checkpoint.
  final bool restoredFromDisk;

  static PreviewFullReplayFrame decode(Map<String, dynamic> data, int cursor) {
    final rows = data['rows'];
    final plot = data['synthetic_plot'];
    final rejected = data['rejected_anchors'];
    final restoreTier = data['restore_tier'];
    if (cursor < 0 ||
        cursor > 11481 ||
        data['cursor'] != cursor ||
        rows is! List ||
        rows.length != (cursor < 128 ? cursor : 128) ||
        (plot != null && (plot is! num || !plot.isFinite || cursor == 0)) ||
        !const {'origin', 'active', 'memory', 'disk'}.contains(restoreTier) ||
        (restoreTier == 'disk' && cursor == 0) ||
        rejected is! int ||
        rejected < 0 ||
        rejected > 638) {
      throw const FormatException('Invalid causal projection');
    }
    final candles = <PineChartCandle>[];
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      final start = (cursor - rows.length + index) * 60000;
      if (row is! List ||
          row.length != 6 ||
          row[0] is! int ||
          row[0] != start ||
          row.skip(1).any((v) => v is! num || !v.isFinite)) {
        throw const FormatException('Unexpected causal row');
      }
      double val(int i) => (row[i] as num).toDouble();
      final candle = PineChartCandle(
        TradeCandle(val(1), val(2), val(3), val(4), sourceVolume: val(5)),
        start,
        start + 60000,
      );
      candle.toPineBar();
      candles.add(candle);
    }
    return PreviewFullReplayFrame._(
      cursor,
      List.unmodifiable(candles),
      (plot as num?)?.toDouble(),
      rejected,
      restoreTier == 'disk',
    );
  }
}
