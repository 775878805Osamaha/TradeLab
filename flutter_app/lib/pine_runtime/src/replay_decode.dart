import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../pine_replay_playback.dart';

typedef ReplayFrameTarget = ({int cursor, int length});
typedef ReplayDecodeResult = ({
  Object? envelope,
  PineReplayPlaybackFrame? frame,
});

/// One bounded frame, one disposable isolate. The caller must await termination
/// before replacing a retired process. A cancelled decoder cannot publish.
final class ReplayDecodeOperation {
  ReplayDecodeOperation(Uint8List bytes, {ReplayFrameTarget? target})
    : this.fromChunks([bytes], target: target);

  ReplayDecodeOperation.fromChunks(
    List<Uint8List> chunks, {
    ReplayFrameTarget? target,
  }) {
    _port.handler = _receive;
    try {
      unawaited(_spawn(TransferableTypedData.fromList(chunks), target));
    } on Object {
      _finish();
    }
  }

  final _port = RawReceivePort();
  final _result = Completer<ReplayDecodeResult>();
  final _started = Completer<bool>();
  final _terminated = Completer<void>();
  Isolate? _isolate;
  bool _cancelled = false;

  Future<ReplayDecodeResult> get result => _result.future;
  Future<bool> get started => _started.future;
  Future<void> get terminated => _terminated.future;

  Future<void> _spawn(
    TransferableTypedData bytes,
    ReplayFrameTarget? target,
  ) async {
    try {
      final isolate = await Isolate.spawn(
        _decode,
        (_port.sendPort, bytes, target),
        paused: true,
        onExit: _port.sendPort,
        onError: _port.sendPort,
        debugName: 'TradeLab Replay response',
      );
      _isolate = isolate;
      if (_cancelled) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        isolate.resume(isolate.pauseCapability!);
      }
    } on Object {
      _finish();
    }
  }

  void _receive(Object? message) {
    if (message == null) {
      _finish();
    } else if (message == 'started') {
      if (!_started.isCompleted) _started.complete(true);
    } else if (!_result.isCompleted) {
      if (message is ReplayDecodeResult) {
        _result.complete(message);
      } else if (message == 'invalid') {
        _result.completeError(const FormatException('Invalid Replay frame'));
      } else {
        _result.completeError(StateError('Replay decode failed'));
      }
    }
  }

  void _finish() {
    _port.close();
    _isolate = null;
    if (!_started.isCompleted) _started.complete(false);
    if (!_result.isCompleted) {
      _result.completeError(StateError('Replay decode stopped'));
    }
    if (!_terminated.isCompleted) _terminated.complete();
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_result.isCompleted) {
      _result.completeError(StateError('Replay decode cancelled'));
    }
    _isolate?.kill(priority: Isolate.immediate);
  }
}

void _decode((SendPort, TransferableTypedData, ReplayFrameTarget?) work) {
  final (destination, bytes, target) = work;
  destination.send('started');
  final Object? response;
  try {
    final raw = jsonDecode(utf8.decode(bytes.materialize().asUint8List()));
    PineReplayPlaybackFrame? frame;
    // Validate and freeze before handing a large result to the UI. Keep the
    // envelope, but don't transfer a second mutable copy of the large payload.
    if (target != null &&
        raw is Map<String, Object?> &&
        raw['ok'] == true &&
        !raw.containsKey('event')) {
      frame = PineReplayPlaybackFrame.fromOwnedJsonReply(
        target.cursor,
        target.length,
        raw,
      );
      raw.remove('frame');
      raw.remove('drawings');
    }
    response = (envelope: raw, frame: frame);
  } on FormatException {
    Isolate.exit(destination, 'invalid');
  }
  Isolate.exit(destination, response);
}
