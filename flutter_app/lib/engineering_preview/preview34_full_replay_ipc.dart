import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';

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

  void _fail() {
    if (_dead) return;
    _dead = true;
    for (final request in _pending.values) {
      request.response
          .completeError(const FormatException('Replay IPC closed'));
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
          request.response
              .completeError(const FormatException('Replay request rejected'));
        }
      }
    } on Object {
      _fail();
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
    final record = _Request(progress);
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
      _fail();
      throw const FormatException('Invalid session geometry');
    }
    final bookmark = data['bookmark'];
    if (bookmark is! Map<String, dynamic>) {
      _fail();
      throw const FormatException('Invalid bookmark envelope');
    }
    final status = bookmark['status'];
    final cursor = bookmark['cursor'];
    if (!const {'disabled', 'empty', 'available', 'rejected'}
            .contains(status) ||
        (status == 'available'
            ? cursor is! int || cursor < 0 || cursor > 11481
            : cursor != null)) {
      _fail();
      throw const FormatException('Invalid bookmark metadata');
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
          throw const FormatException('Incomplete preparation');
        }
        return 638;
      })
    );
  }

  Future<void> verify() async {
    final data = await _send('audit').$2;
    if (data['checked'] != 638 ||
        data['rejected'] != 0 ||
        data['complete'] != true) {
      throw const FormatException('Index not verified');
    }
  }

  (int, Future<PreviewFullReplayFrame>) seek(int cursor) {
    RangeError.checkValueInInterval(cursor, 0, 11481);
    final request = _send('seek', args: {'cursor': cursor});
    return (
      request.$1,
      request.$2.then((data) => PreviewFullReplayFrame.decode(data, cursor))
    );
  }

  Future<void> cancel(int target) async {
    await _send('cancel', args: {'target': target}).$2;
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

  static Future<_AndroidReplayWire> launch() async {
    final available = await _channel
        .invokeMethod<bool>('available')
        .timeout(const Duration(seconds: 2));
    if (available != true)
      throw StateError('Android Replay worker is unavailable');
    final generation = await _channel
        .invokeMethod<String>('launch')
        .timeout(const Duration(seconds: 18));
    if (generation == null ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(generation)) {
      throw const FormatException('Invalid Android Replay generation');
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

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _channel.invokeMethod<void>('close', generation);
  }

  @override
  void abort() => close().ignore();
}

final class _Request {
  _Request(this.progress);
  final void Function(int)? progress;
  int saved = 0;
  final response = Completer<Map<String, dynamic>>();
}

final class PreviewFullReplayFrame {
  const PreviewFullReplayFrame._(
      this.cursor, this.candles, this.plot, this.rejectedAnchors);
  final int cursor;
  final List<PineChartCandle> candles;
  final double? plot;
  final int rejectedAnchors;

  static PreviewFullReplayFrame decode(Map<String, dynamic> data, int cursor) {
    final rows = data['rows'];
    final plot = data['synthetic_plot'];
    final rejected = data['rejected_anchors'];
    if (cursor < 0 ||
        cursor > 11481 ||
        data['cursor'] != cursor ||
        rows is! List ||
        rows.length != (cursor < 128 ? cursor : 128) ||
        (plot != null && (plot is! num || !plot.isFinite || cursor == 0)) ||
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
          start + 60000);
      candle.toPineBar();
      candles.add(candle);
    }
    return PreviewFullReplayFrame._(cursor, List.unmodifiable(candles),
        (plot as num?)?.toDouble(), rejected);
  }
}
