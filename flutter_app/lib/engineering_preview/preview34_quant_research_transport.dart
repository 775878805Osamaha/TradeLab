import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One bounded wire contract; Android uses a process owned by Binder, not a
/// desktop subprocess. The Android host verifies capability before leasing it.
/// Neither transport accepts host paths or credentials from this Dart API.
final class PreviewQuantResearchTransport {
  PreviewQuantResearchTransport._(this._wire) {
    _subscription = _wire.output.listen(
      _consume,
      onDone: _fail,
      onError: (Object _) => _fail(),
    );
  }

  static const _python = String.fromEnvironment('TRADELAB_RESEARCH_PYTHON');
  static const _module = String.fromEnvironment('TRADELAB_RESEARCH_MODULE_DIR');
  static const _state = String.fromEnvironment('TRADELAB_RESEARCH_STATE_DIR');
  static const _archive = String.fromEnvironment(
    'TRADELAB_RESEARCH_ARCHIVE_CONFIG',
  );

  static bool get enabled =>
      !kIsWeb &&
      (Platform.isAndroid ||
          (Platform.isLinux &&
              [
                _python,
                _module,
                _state,
                _archive,
              ].every((path) => path.startsWith('/'))));

  static Future<PreviewQuantResearchTransport> launch() async {
    if (!enabled) throw const PreviewQuantResearchError('unavailable');
    if (Platform.isAndroid) return launchAndroid();
    return PreviewQuantResearchTransport._(
      _ProcessResearchWire(
        await Process.start(
          _python,
          [
            '-B',
            '-E',
            '-s',
            '-m',
            'desk_agent_bridge',
            '--root',
            _state,
            '--archive-config',
            _archive,
          ],
          workingDirectory: _module,
          includeParentEnvironment: false,
          environment: const {'LC_ALL': 'C.UTF-8'},
        ),
      ),
    );
  }

  @visibleForTesting
  static Future<PreviewQuantResearchTransport> launchAndroid({
    MethodChannel channel = const MethodChannel(
      'tradelab.preview.quantResearch',
    ),
  }) async =>
      PreviewQuantResearchTransport._(
        await _AndroidResearchWire.launch(channel),
      );

  static const _limit = 32768;
  final _ResearchWire _wire;
  late final StreamSubscription<List<int>> _subscription;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _line = <int>[];
  var _serial = 0;
  var _closed = false;
  Future<void>? _closing;

  Future<Map<String, dynamic>> request(
    String op, [
    Map<String, Object?> args = const {},
  ]) async {
    if (_closed || _pending.length >= 4 || _serial >= 0x7ffffffe) {
      throw const PreviewQuantResearchError('unavailable');
    }
    final id = _serial + 1;
    final frame = jsonEncode({...args, 'id': id, 'op': op});
    if (utf8.encode(frame).length + 1 > _limit) {
      throw const PreviewQuantResearchError('bad_input');
    }
    _serial = id;
    final pending = Completer<Map<String, dynamic>>();
    _pending[id] = pending;
    try {
      unawaited(_wire.send(frame).catchError((Object _) => _fail()));
      return await pending.future.timeout(const Duration(seconds: 35));
    } on TimeoutException {
      _fail();
      throw const PreviewQuantResearchError('timeout');
    } finally {
      _pending.remove(id);
    }
  }

  void _consume(List<int> bytes) {
    if (_closed) return;
    try {
      for (final byte in bytes) {
        if (byte != 10) {
          if (_line.length >= _limit - 1) throw const FormatException();
          _line.add(byte);
          continue;
        }
        final raw = jsonDecode(utf8.decode(_line));
        _line.clear();
        if (raw is! Map<String, dynamic> ||
            raw.length != 2 ||
            raw['id'] is! int) {
          throw const FormatException();
        }
        final result = raw['result'];
        final error = raw['error'];
        if (result is! Map<String, dynamic> &&
            (error is! String || !RegExp(r'^[a-z_]{1,40}$').hasMatch(error))) {
          throw const FormatException();
        }
        final reply = _pending.remove(raw['id']);
        if (reply == null) throw const FormatException();
        if (result is Map<String, dynamic>) {
          reply.complete(result);
        } else {
          reply.completeError(PreviewQuantResearchError(error as String));
        }
      }
    } on Object {
      _fail();
    }
  }

  void _completeRetired() {
    for (final reply in _pending.values) {
      reply.completeError(const PreviewQuantResearchError('worker_lost'));
    }
    _pending.clear();
  }

  void _fail() {
    if (_closed) return;
    _closed = true;
    _completeRetired();
    _wire.abort();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final live = !_closed;
    _closed = true;
    _completeRetired();
    try {
      if (live) await _wire.close().timeout(const Duration(seconds: 3));
    } on Object {
      _wire.abort();
    } finally {
      // A retired Android read may finish only after closing the native pipe.
      await _subscription.cancel().timeout(
            const Duration(seconds: 3),
            onTimeout: () {},
          );
    }
  }
}

abstract interface class _ResearchWire {
  Stream<List<int>> get output;
  Future<void> send(String line);
  Future<void> close();
  void abort();
}

final class _ProcessResearchWire implements _ResearchWire {
  _ProcessResearchWire(this.process) {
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

final class _AndroidResearchWire implements _ResearchWire {
  _AndroidResearchWire(this._channel, this._generation);
  final MethodChannel _channel;
  final String _generation;
  Future<void>? _closing;
  Future<void> _writeTail = Future<void>.value();

  static Future<_AndroidResearchWire> launch(MethodChannel channel) async {
    try {
      final stage = await channel
          .invokeMethod<Object>('preflight')
          .timeout(const Duration(seconds: 3));
      if (stage != 'ready') {
        const known = {
          'runtime_unqualified',
          'archive_not_admitted',
          'worker_busy',
          'android_abi',
          'android_api',
        };
        if (stage == 'research_sqlite_runtime') {
          throw const PreviewQuantResearchError('runtime_unqualified');
        }
        throw PreviewQuantResearchError(
          stage is String && known.contains(stage) ? stage : 'unavailable',
        );
      }
      final token = await channel
          .invokeMethod<String>('launch')
          .timeout(const Duration(seconds: 26));
      if (token == null ||
          !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(token)) {
        throw const PreviewQuantResearchError('invalid_reply');
      }
      return _AndroidResearchWire(channel, token);
    } on PreviewQuantResearchError {
      rethrow;
    } on TimeoutException {
      throw const PreviewQuantResearchError('timeout');
    } on Object {
      throw const PreviewQuantResearchError('unavailable');
    }
  }

  @override
  Stream<List<int>> get output async* {
    while (_closing == null) {
      final line = await _channel.invokeMethod<String>('receive', _generation);
      if (_closing != null || line == null) return;
      if (line.isEmpty || line.contains('\n') || line.contains('\r')) {
        throw const FormatException();
      }
      final bytes = utf8.encode(line);
      if (bytes.length >= PreviewQuantResearchTransport._limit) {
        throw const FormatException();
      }
      yield [...bytes, 10];
    }
  }

  @override
  Future<void> send(String line) {
    final next = _writeTail.then((_) async {
      if (_closing != null)
        throw const PreviewQuantResearchError('worker_lost');
      await _channel.invokeMethod<void>(
          'send', {'generation': _generation, 'line': line});
    });
    // Keep subsequent cancellation/close independent from rejected writes.
    _writeTail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<void> close() =>
      _closing ??= _channel.invokeMethod<void>('close', _generation);
  @override
  void abort() => close().ignore();
}

final class PreviewQuantResearchError implements Exception {
  const PreviewQuantResearchError(this.code);
  final String code;
}
