import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'pine_replay_playback.dart';
import 'src/replay_decode.dart';
import 'src/replay_open_prepare.dart';

const _replayFrameBytes = 16 * 1024 * 1024;
const _replayInlineJsonBytes = 64 * 1024;

typedef _ReplayWireFrame = ({List<Uint8List> chunks, int bytes});

Uint8List _inlineBuffer(_ReplayWireFrame line) {
  if (line.chunks.length == 1) return line.chunks.single;
  final builder = BytesBuilder(copy: false);
  for (final chunk in line.chunks) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

Stream<_ReplayWireFrame> _boundedFrames(Stream<List<int>> source) async* {
  var pending = <Uint8List>[];
  var bytes = 0;
  await for (final chunk in source) {
    var from = 0;
    while (from < chunk.length) {
      final end = chunk.indexOf(10, from);
      final length = (end == -1 ? chunk.length : end) - from;
      if (bytes + length > _replayFrameBytes) {
        throw const FormatException('Replay response exceeds transport limit');
      }
      if (length != 0) {
        pending.add(
          chunk is Uint8List
              ? Uint8List.sublistView(chunk, from, from + length)
              : Uint8List.fromList(chunk.sublist(from, from + length)),
        );
        bytes += length;
      }
      if (end == -1) break;
      // Do not flatten a whole response on the UI isolate before transferring.
      final frame = (chunks: pending, bytes: bytes);
      pending = <Uint8List>[];
      bytes = 0;
      yield frame;
      from = end + 1;
    }
  }
  if (bytes != 0) {
    throw const FormatException('Unterminated Replay response');
  }
}

/// Private process-backed causal Replay transport. Not registered in TradeLab.
///
/// Intended for opted-in host/native experiments. Android needs a separately
/// verified process launcher and packaging; this does not ship either.
final class PineReplayProcess
    implements PineReplayPlaybackWorker, PineReplayPreparedFrameWorker {
  PineReplayProcess._(this._process, this.commandTimeout) {
    _responses = StreamIterator(_boundedFrames(_process.stdout));
    // Drain stderr to prevent a blocked child. Don't forward private diagnostics.
    unawaited(_process.stderr.drain<void>());
  }

  static Future<PineReplayProcess> start({
    required String executable,
    required List<String> arguments,
    Map<String, String> environment = const {},
    Duration commandTimeout = const Duration(seconds: 45),
  }) async {
    if (commandTimeout <= Duration.zero) {
      throw ArgumentError.value(commandTimeout, 'commandTimeout');
    }
    final process = await Process.start(
      executable,
      List<String>.of(arguments),
      environment: Map<String, String>.of(environment),
      includeParentEnvironment: false,
      runInShell: false,
    );
    return PineReplayProcess._(process, commandTimeout);
  }

  final Process _process;
  final Duration commandTimeout;
  late final StreamIterator<_ReplayWireFrame> _responses;
  Future<void> _tail = Future<void>.value();
  Future<void>? _shutdown;
  ReplayDecodeOperation? _decoder;
  ReplayOpenPreparation? _openPreparation;
  int _generation = 0;
  bool _closed = false;
  int _queued = 0;

  Future<Map<String, Object?>> open({
    required Map<String, Object?> series,
    required List<Map<String, Object?>> scripts,
    int stride = 128,
    int checkpoints = 4,
  }) => _command('open', {
    'series': series,
    'scripts': scripts,
    'stride': stride,
    'checkpoints': checkpoints,
  });

  /// Opens a private, atomically published, single-line UTF-8 JSON snapshot
  /// whose root has only series, scripts, stride and checkpoints. The host must keep it stable
  /// until this call completes; the child still validates the normal envelope.
  Future<Map<String, Object?>> openPrepared(File snapshot) =>
      _command('open', const {}, null, null, null, null, null, snapshot);

  @override
  Future<Map<String, Object?>> seek(int cursor) =>
      _command('seek', {'cursor': cursor});

  @override
  Future<PineReplayPlaybackFrame> seekFrame(int cursor, int length) async {
    PineReplayPlaybackFrame? prepared;
    final reply = await _command(
      'seek',
      {'cursor': cursor},
      null,
      null,
      null,
      (cursor: cursor, length: length),
      (value) => prepared = value,
    );
    return prepared ?? PineReplayPlaybackFrame.fromReply(cursor, length, reply);
  }

  /// Explicitly saves the current closed causal position when a trusted host
  /// configured an owner-only cache directory before launching the child.
  Future<Map<String, Object?>> persistCheckpoint() => _command('persist');

  /// Runs on the isolated child; progress contains counts only, never frames.
  /// A trusted host must authorize this exact input route in the child.
  Future<Map<String, Object?>> prepareIndex(
    List<int> targets, {
    required void Function(int completed, int total) onProgress,
  }) => _command(
    'prepare_index',
    {'targets': List<int>.of(targets)},
    onProgress,
    targets.length,
  );

  /// Counts authenticated directory entries only. No checkpoint state, frame
  /// or anchor positions may be returned by this command.
  Future<int> inspectIndex() async {
    final reply = await _command('inspect_index');
    if (reply['ok'] != true) {
      throw StateError('Authenticated Replay inspection unavailable');
    }
    return reply['authenticated_index_candidates'] as int;
  }

  /// Deep, read-only authenticated verification; the host must authorize
  /// the exact causal input prefix. No state is returned or attached to the
  /// visible chart, even when an individual checkpoint is rejected.
  Future<({int checked, int rejected})> auditIndex({
    required void Function(int checked, int total, int rejected) onProgress,
  }) async {
    final reply = await _command(
      'verify_index',
      const {},
      null,
      null,
      onProgress,
    );
    if (reply['ok'] != true) {
      throw StateError('Authenticated Replay audit unavailable');
    }
    final counts = reply['index_audit'] as Map<String, dynamic>;
    return (
      checked: counts['checked'] as int,
      rejected: counts['rejected'] as int,
    );
  }

  Future<Map<String, Object?>> forward() => _command('forward');
  Future<Map<String, Object?>> backward() => _command('backward');
  Future<Map<String, Object?>> pause() => _command('pause');
  Future<Map<String, Object?>> resume(double speed) =>
      _command('resume', {'speed': speed});
  Future<Map<String, Object?>> poll({int maxSteps = 32}) =>
      _command('poll', {'max_steps': maxSteps});
  Future<Map<String, Object?>> closeSession() => _command('close');

  Future<Map<String, Object?>> _command(
    String command, [
    Map<String, Object?> fields = const {},
    void Function(int, int)? onIndexProgress,
    int? expectedIndexTargets,
    void Function(int, int, int)? onAuditProgress,
    ReplayFrameTarget? frameTarget,
    void Function(PineReplayPlaybackFrame?)? onPreparedFrame,
    File? openSnapshot,
  ]) {
    if (_closed || _queued >= 32) {
      return Future.error(StateError('Replay process closed or queue full'));
    }
    // Copy input at submission. Generation cannot be captured until dispatch.
    final payload = openSnapshot == null ? jsonEncode(fields) : null;
    _queued++;
    final result = _tail.then((_) async {
      if (_closed) throw StateError('Replay process is closed');
      final List<int> bytes;
      if (openSnapshot != null) {
        final preparation = ReplayOpenPreparation(
          openSnapshot,
          _generation,
          _replayFrameBytes,
        );
        _openPreparation = preparation;
        try {
          bytes = await preparation.bytes.timeout(commandTimeout);
          await preparation.terminated.timeout(commandTimeout);
        } finally {
          preparation.cancel();
          await preparation.terminated.timeout(commandTimeout);
          _openPreparation = null;
        }
      } else {
        final frame =
            '{"version":1,"command":"$command",'
            '"generation":$_generation${payload!.length > 2 ? ',${payload.substring(1)}' : '}'}\n';
        bytes = utf8.encode(frame);
      }
      if (_closed) throw StateError('Replay process is closed');
      if (bytes.length > _replayFrameBytes + 1) {
        throw ArgumentError('Replay frame exceeds transport limit');
      }
      try {
        _process.stdin.add(bytes);
        await _process.stdin.flush().timeout(commandTimeout);
        var completed = 0;
        int? auditTotal;
        var rejected = 0;
        Object? raw;
        PineReplayPlaybackFrame? prepared;
        while (true) {
          final found = await _responses.moveNext().timeout(commandTimeout);
          if (!found) throw StateError('Replay process ended without a reply');
          final line = _responses.current;
          // Progress and small control messages stay on the same event loop.
          // A large state frame may take multiple UI frames to parse. Do not
          // let this isolated preview parse it synchronously on Flutter's isolate.
          if (line.bytes <= _replayInlineJsonBytes) {
            try {
              raw = jsonDecode(utf8.decode(_inlineBuffer(line)));
            } finally {
              line.chunks.clear();
            }
          } else {
            final decoder = ReplayDecodeOperation.fromChunks(
              line.chunks,
              target: frameTarget,
            );
            // The transfer synchronously owns its one contiguous copy. Do
            // not keep raw bytes pinned by StreamIterator.current while idle.
            line.chunks.clear();
            _decoder = decoder;
            final decoded = await decoder.result.timeout(commandTimeout);
            await decoder.terminated.timeout(commandTimeout);
            _decoder = null;
            raw = decoded.envelope;
            prepared = decoded.frame;
          }
          if (_closed) throw StateError('Replay process is closed');
          if (raw is! Map<String, dynamic> || !raw.containsKey('event')) break;
          if (command == 'verify_index') {
            final checked = raw['checked'];
            final total = raw['total'];
            final failed = raw['rejected'];
            if (onAuditProgress == null ||
                raw.length != 6 ||
                raw['version'] != 1 ||
                raw['event'] != 'index_audit_progress' ||
                raw['generation'] != _generation ||
                checked is! int ||
                checked != completed + 1 ||
                total is! int ||
                total < checked ||
                total > 2048 ||
                (auditTotal != null && total != auditTotal) ||
                failed is! int ||
                failed < rejected ||
                failed > rejected + 1) {
              throw const FormatException('Invalid Replay audit progress');
            }
            completed = checked;
            auditTotal = total;
            rejected = failed;
            onAuditProgress(checked, total, failed);
            continue;
          }
          if (onIndexProgress == null ||
              raw.length != 5 ||
              raw['version'] != 1 ||
              raw['event'] != 'index_progress' ||
              raw['generation'] != _generation ||
              raw['completed'] is! int ||
              raw['completed'] != completed + 1 ||
              raw['total'] is! int ||
              raw['total'] != expectedIndexTargets ||
              completed >= expectedIndexTargets!) {
            throw const FormatException('Invalid Replay index progress');
          }
          onIndexProgress(++completed, expectedIndexTargets);
        }
        if (command == 'prepare_index' &&
            raw is Map<String, dynamic> &&
            raw['ok'] == true &&
            (completed != expectedIndexTargets ||
                raw['indexed_targets'] != expectedIndexTargets)) {
          throw const FormatException('Incomplete Replay index progress');
        }
        if (raw is! Map<String, dynamic> ||
            raw['version'] != 1 ||
            raw['ok'] is! bool ||
            raw['generation'] is! int) {
          throw const FormatException('Invalid Replay response envelope');
        }
        if (command == 'inspect_index' && raw['ok'] == true) {
          const expected = {
            'version',
            'ok',
            'generation',
            'cursor',
            'length',
            'running',
            'authenticated_index_candidates',
          };
          final count = raw['authenticated_index_candidates'];
          if (raw.length != expected.length ||
              !expected.containsAll(raw.keys) ||
              count is! int ||
              count < 0 ||
              count > 2048) {
            throw const FormatException('Invalid Replay index discovery');
          }
        }
        if (command == 'verify_index' && raw['ok'] == true) {
          const expected = {
            'version',
            'ok',
            'generation',
            'cursor',
            'length',
            'running',
            'index_audit',
          };
          final report = raw['index_audit'];
          if (raw.length != expected.length ||
              !expected.containsAll(raw.keys) ||
              report is! Map<String, dynamic> ||
              report.length != 2 ||
              report['checked'] != completed ||
              report['rejected'] != rejected ||
              completed != (auditTotal ?? 0)) {
            throw const FormatException('Invalid Replay audit completion');
          }
        }
        final generation = raw['generation'] as int;
        final changed =
            raw['ok'] == true && (command == 'open' || command == 'close');
        if (generation != _generation + (changed ? 1 : 0)) {
          throw const FormatException('Invalid Replay response generation');
        }
        if (frameTarget != null && raw['ok'] == true) {
          prepared ??= PineReplayPlaybackFrame.fromReply(
            frameTarget.cursor,
            frameTarget.length,
            raw,
          );
        }
        _generation = generation;
        onPreparedFrame?.call(prepared);
        return Map<String, Object?>.unmodifiable(raw);
      } on Object {
        // Responses are ordered; after timeout or corrupted framing this
        // pipe is not reusable. The caller can reopen inputs on a fresh child.
        await dispose();
        rethrow;
      }
    });
    _tail = result.then<void>(
      (_) {
        _queued--;
      },
      onError: (Object _, StackTrace __) {
        _queued--;
      },
    );
    return result;
  }

  /// Stops the process, also cancelling any in-flight execution. Checkpoints
  /// belong to the process; reopen and seek on a new transport after a crash.
  @override
  Future<void> dispose() => _shutdown ??= _dispose();

  Future<void> _dispose() async {
    _closed = true;
    final decoder = _decoder;
    _decoder = null;
    decoder?.cancel();
    final preparation = _openPreparation;
    _openPreparation = null;
    preparation?.cancel();
    _process.kill();
    // A child can ignore SIGTERM and keep its stdout open. The read-side
    // cancellation must not block the escalation deadline.
    final drain = _responses.cancel();
    await Future.wait<void>([
      drain,
      _awaitExit(),
      if (decoder != null) decoder.terminated,
      if (preparation != null) preparation.terminated,
    ], eagerError: false).timeout(const Duration(seconds: 5));
  }

  Future<void> _awaitExit() async {
    try {
      await _process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _process.kill(ProcessSignal.sigkill);
      await _process.exitCode.timeout(const Duration(seconds: 2));
    }
  }
}
