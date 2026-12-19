import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Production Android is not enabled by the Linux qualification flags.
/// No file path, command or credential comes from a user message.
final class PreviewQuantResearchTransport {
  PreviewQuantResearchTransport._(this._process) {
    _process.stderr.drain<void>().ignore();
    _process.stdin.done.ignore();
    _subscription = _process.stdout
        .listen(_consume, onDone: _fail, onError: (Object _) => _fail());
  }

  static const _python = String.fromEnvironment('TRADELAB_RESEARCH_PYTHON');
  static const _module = String.fromEnvironment('TRADELAB_RESEARCH_MODULE_DIR');
  static const _state = String.fromEnvironment('TRADELAB_RESEARCH_STATE_DIR');
  static const _archive =
      String.fromEnvironment('TRADELAB_RESEARCH_ARCHIVE_CONFIG');

  static bool get enabled =>
      !kIsWeb &&
      Platform.isLinux &&
      [_python, _module, _state, _archive]
          .every((path) => path.startsWith('/'));

  static Future<PreviewQuantResearchTransport> launch() async {
    if (!enabled) throw const PreviewQuantResearchError('unavailable');
    return PreviewQuantResearchTransport._(await Process.start(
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
    ));
  }

  static const _limit = 32768;
  final Process _process;
  late final StreamSubscription<List<int>> _subscription;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _line = <int>[];
  var _serial = 0;
  var _closed = false;

  Future<Map<String, dynamic>> request(String op,
      [Map<String, Object?> args = const {}]) async {
    if (_closed || _pending.length >= 4) {
      throw const PreviewQuantResearchError('unavailable');
    }
    final id = ++_serial;
    final frame = jsonEncode({...args, 'id': id, 'op': op});
    if (utf8.encode(frame).length + 1 > _limit) {
      throw const PreviewQuantResearchError('bad_input');
    }
    final pending = Completer<Map<String, dynamic>>();
    _pending[id] = pending;
    try {
      _process.stdin.writeln(frame);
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
        final reply = _pending.remove(raw['id']);
        if (reply == null) throw const FormatException();
        if (raw['result'] case final Map<String, dynamic> result) {
          reply.complete(result);
        } else {
          final error = raw['error'];
          reply.completeError(PreviewQuantResearchError(
            error is String && RegExp(r'^[a-z_]{1,40}$').hasMatch(error)
                ? error
                : 'invalid_reply',
          ));
        }
      }
    } on Object {
      _fail();
    }
  }

  void _fail() {
    for (final reply in _pending.values) {
      if (!reply.isCompleted) {
        reply.completeError(const PreviewQuantResearchError('worker_lost'));
      }
    }
    _pending.clear();
    if (!_closed) {
      _closed = true;
      // A failed owned worker ought not retain a background lease.
      _process.kill(ProcessSignal.sigkill);
    }
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _fail();
      _process.stdin.close().ignore();
      try {
        await _process.exitCode.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        _process.kill(ProcessSignal.sigkill);
      }
    }
    await _subscription.cancel();
  }
}

final class PreviewQuantResearchError implements Exception {
  const PreviewQuantResearchError(this.code);
  final String code;
}
