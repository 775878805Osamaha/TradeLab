import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Reads one host-owned snapshot and assembles its versioned request off the
/// caller's isolate. The process never receives a path or opens a host file.
final class ReplayOpenPreparation {
  ReplayOpenPreparation(File snapshot, int generation, int limit) {
    _port.handler = _receive;
    unawaited(_spawn(snapshot.path, generation, limit));
  }

  final _port = RawReceivePort();
  final _bytes = Completer<Uint8List>();
  final _done = Completer<void>();
  Isolate? _isolate;
  bool _cancelled = false;

  Future<Uint8List> get bytes => _bytes.future;
  Future<void> get terminated => _done.future;

  Future<void> _spawn(String path, int generation, int limit) async {
    try {
      final isolate = await Isolate.spawn(
        _prepare,
        (_port.sendPort, path, generation, limit),
        paused: true,
        onError: _port.sendPort,
        onExit: _port.sendPort,
        debugName: 'TradeLab Replay open preparation',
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
    } else if (!_bytes.isCompleted) {
      if (message is Uint8List) {
        _bytes.complete(message);
      } else {
        _bytes.completeError(
          const FormatException('Invalid Replay input snapshot'),
        );
      }
    }
  }

  void _finish() {
    _port.close();
    _isolate = null;
    if (!_bytes.isCompleted) {
      _bytes.completeError(StateError('Replay open preparation ended'));
    }
    if (!_done.isCompleted) _done.complete();
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_bytes.isCompleted) {
      _bytes.completeError(StateError('Replay open preparation cancelled'));
    }
    _isolate?.kill(priority: Isolate.immediate);
  }
}

void _prepare((SendPort, String, int, int) work) {
  final (destination, path, generation, limit) = work;
  try {
    // Only regular files are accepted. The length check after opening bounds
    // the read even when the privately published file changes.
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('Replay input must be a regular file');
    }
    final input = File(path).openSync();
    final Uint8List raw;
    try {
      final size = input.lengthSync();
      if (size <= 0 || size > limit) throw const FormatException();
      raw = input.readSync(size + 1);
      if (raw.length != size) throw const FormatException();
    } finally {
      input.closeSync();
    }
    // Keep the exact JSON bytes. Re-encoding a decoded map would silently
    // collapse duplicate keys before the worker's strict parser saw them.
    // Literal CR/LF are forbidden by the private one-record file format;
    // escaped line breaks and UTF-8 strings pass through unchanged.
    if (raw.length < 3 ||
        raw.first != 0x7b ||
        raw.last != 0x7d ||
        raw.indexOf(10) != -1 ||
        raw.indexOf(13) != -1) {
      throw const FormatException();
    }
    final header = ascii.encode(
      '{"version":1,"command":"open","generation":$generation,',
    );
    final frameLength = header.length + raw.length - 1;
    if (frameLength > limit) throw const FormatException();
    final framed = Uint8List(frameLength + 1);
    framed.setRange(0, header.length, header);
    framed.setRange(header.length, frameLength, raw, 1);
    framed[frameLength] = 10;
    // This isolate exits; transfer ownership without copying the result back.
    Isolate.exit(destination, framed);
  } on Object {
    Isolate.exit(destination, 'invalid');
  }
}
