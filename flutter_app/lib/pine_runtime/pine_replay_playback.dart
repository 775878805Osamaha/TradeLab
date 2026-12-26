import 'dart:async';
import 'dart:collection';

/// Minimum interface of an already-opened, private causal replay worker.
abstract interface class PineReplayPlaybackWorker {
  Future<Map<String, Object?>> seek(int cursor);
  Future<void> dispose();
}

/// Real transports can prepare the immutable frame off the UI isolate without
/// changing the small in-memory worker contract or the causal selection fence.
abstract interface class PineReplayPreparedFrameWorker {
  Future<PineReplayPlaybackFrame> seekFrame(int cursor, int length);
}

/// The host owns the immutable feed/inputs for this binding and creates a
/// separate playback child, not the indexing worker or editor's pricing client.
final class PineReplayPlaybackBinding {
  PineReplayPlaybackBinding({
    required this.symbol,
    required this.timeframe,
    required this.length,
    required this.openWorker,
    this.closeAt,
  }) {
    if (length < 1 || length > 100000) throw RangeError.value(length);
    if (symbol.trim().isEmpty || timeframe.trim().isEmpty) {
      throw ArgumentError(
        'Replay binding must identify its symbol and timeframe',
      );
    }
  }

  final String symbol, timeframe;
  final int Function(int cursor)? closeAt;
  final int length;
  final Future<PineReplayPlaybackWorker> Function() openWorker;
}

final class PineReplayPlaybackFrame {
  const PineReplayPlaybackFrame._(this.cursor, this.frame, this.drawings);

  final int cursor;
  final Map<String, Object?> frame;
  final Map<String, Object?> drawings;

  static Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
      Map.unmodifiable(value.map((key, val) => MapEntry(key, _freeze(val))));

  static Object? _freeze(Object? value) => switch (value) {
    Map<String, Object?> map => _freezeMap(map),
    List<Object?> list => List<Object?>.unmodifiable(list.map(_freeze)),
    _ => value,
  };

  static PineReplayPlaybackFrame fromReply(
    int target,
    int length,
    Map<String, Object?> reply,
  ) => _checked(target, length, reply, _freezeMap);

  /// Seals decoder-owned JSON in place to avoid a second backing tree. Callers
  /// must have exclusive ownership of every container, as with fresh JSON.
  static PineReplayPlaybackFrame fromOwnedJsonReply(
    int target,
    int length,
    Map<String, Object?> reply,
  ) => _checked(target, length, reply, _sealOwnedMap);

  static Map<String, Object?> _sealOwnedMap(Map<String, Object?> map) {
    // Value replacement preserves keys and their insertion order. Views and
    // all descendant views escape; the mutable backing containers do not.
    map.updateAll((_, value) => _sealOwned(value));
    return UnmodifiableMapView(map);
  }

  static Object? _sealOwned(Object? value) {
    if (value is Map<String, Object?>) return _sealOwnedMap(value);
    if (value is List<Object?>) {
      for (var i = 0; i < value.length; i++) {
        value[i] = _sealOwned(value[i]);
      }
      return UnmodifiableListView(value);
    }
    return value;
  }

  static PineReplayPlaybackFrame _checked(
    int target,
    int length,
    Map<String, Object?> reply,
    Map<String, Object?> Function(Map<String, Object?>) seal,
  ) {
    final frame = reply['frame'];
    final drawings = reply['drawings'];
    if (reply['ok'] != true ||
        reply['cursor'] != target ||
        reply['length'] != length ||
        frame is! Map<String, Object?> ||
        frame['cursor'] != target ||
        drawings is! Map<String, Object?>) {
      throw const FormatException('Unpublishable Replay frame');
    }
    return PineReplayPlaybackFrame._(target, seal(frame), seal(drawings));
  }
}

/// Closed diagnostic vocabulary, safe for local export and display.
enum PineReplayFailureStage {
  input,
  workerStart,
  workerOpen,
  replayNativeImport,
  replayDirectory,
  replayStore,
  replayDispatch,
  executeSeek,
  validateFrame,
  deadline,
}

final class PineReplayPlaybackFailure implements Exception {
  const PineReplayPlaybackFailure(this.stage);
  final PineReplayFailureStage stage;
}

/// A single visible playback lane, with at most one child and one pending seek.
/// Context changes, cancellations and a newer scrub supersede old receipts.
/// Keeps the last successful frame for same-context recovery, never across a
/// symbol/timeframe/input change. All expensive work runs in the owned worker.
final class PineReplayPlayback {
  PineReplayPlayback({required void Function() onChanged})
    : _onChanged = onChanged;

  final void Function() _onChanged;
  PineReplayPlaybackBinding? _binding;
  PineReplayPlaybackWorker? _worker;
  bool _busy = false;
  bool _closed = false;
  int _revision = 0;
  int? _pending;
  int? _active;
  Future<void> _retired = Future<void>.value();
  PineReplayPlaybackFrame? _frame;
  PineReplayFailureStage? _failureStage;
  int? _failedTarget;

  PineReplayPlaybackFrame? get frame => _frame;
  bool get busy => _busy;
  bool get failed => _failureStage != null;
  PineReplayFailureStage? get failureStage => _failureStage;
  int? get requestedCursor => _pending ?? _active ?? _failedTarget ?? _frame?.cursor;
  int? get contextLength => _binding?.length;

  void setBinding(PineReplayPlaybackBinding binding) {
    if (_closed) throw StateError('Closed Replay playback');
    if (identical(_binding, binding)) return;
    _binding = binding;
    _frame = null;
    _interrupt();
    _onChanged();
  }

  void seek(int target) {
    final length = _binding?.length;
    if (_closed || length == null || target < 0 || target > length) {
      throw RangeError.value(target, 'cursor');
    }
    if ((_pending ?? _active) == target ||
        (!_busy && !failed && _frame?.cursor == target)) {
      return;
    }
    _pending = target;
    _failureStage = null;
    _failedTarget = null;
    _onChanged();
    if (!_busy) unawaited(_work());
  }

  void retry() {
    final target = _failedTarget;
    if (target != null && !_closed) seek(target);
  }

  void cancel() {
    if (_closed) return;
    _interrupt();
    _onChanged();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _interrupt();
  }

  Future<void> _quietClose(PineReplayPlaybackWorker? worker) async {
    try {
      await worker?.dispose();
    } on Object {
      // A retired worker cannot publish; keep its transport error private.
    }
  }

  void _interrupt() {
    _revision++;
    _pending = null;
    _active = null;
    _failureStage = null;
    _failedTarget = null;
    final owned = _worker;
    _worker = null;
    // Start actual shutdown now, then fence any replacement until it returns.
    if (owned != null) {
      final closing = _quietClose(owned);
      _retired = Future.wait<void>([_retired, closing]).then<void>((_) {});
    }
  }

  Future<void> _work() async {
    _busy = true;
    _onChanged();
    try {
      while (!_closed && _pending != null) {
        final target = _pending!;
        final binding = _binding!;
        final revision = _revision;
        _pending = null;
        _active = target;
        var phase = PineReplayFailureStage.workerStart;
        try {
          await _retired;
          if (_closed || revision != _revision) continue;
          if (_worker == null) {
            final candidate = await binding.openWorker();
            if (_closed || revision != _revision) {
              await _quietClose(candidate);
              continue;
            }
            _worker = candidate;
          }
          final worker = _worker!;
          phase = PineReplayFailureStage.executeSeek;
          final PineReplayPlaybackFrame frame;
          if (worker is PineReplayPreparedFrameWorker) {
            frame = await (worker as PineReplayPreparedFrameWorker).seekFrame(
              target,
              binding.length,
            );
          } else {
            final reply = await worker.seek(target);
            if (_closed || revision != _revision || _pending != null) continue;
            phase = PineReplayFailureStage.validateFrame;
            frame = PineReplayPlaybackFrame.fromReply(
              target,
              binding.length,
              reply,
            );
          }
          if (_closed || revision != _revision || _pending != null) continue;
          final closeAt = binding.closeAt;
          if (frame.cursor != target || (target > 0 && closeAt != null &&
              frame.frame['time_close'] != closeAt(target))) {
            throw const PineReplayPlaybackFailure(PineReplayFailureStage.validateFrame);
          }
          _frame = frame;
          _failureStage = null;
          _failedTarget = null;
          _onChanged();
        } on Object catch (error) {
          if (!_closed && revision == _revision) {
            final failed = _worker;
            _worker = null;
            await _quietClose(failed);
            if (!_closed && revision == _revision && _pending == null) {
              _failedTarget = target;
              _failureStage = switch (error) {
                PineReplayPlaybackFailure() => error.stage,
                TimeoutException() => PineReplayFailureStage.deadline,
                FormatException() when phase == PineReplayFailureStage.executeSeek =>
                  PineReplayFailureStage.validateFrame,
                _ => phase,
              };
              _onChanged();
            }
          }
        } finally {
          _active = null;
        }
      }
    } finally {
      _busy = false;
      if (!_closed) _onChanged();
    }
  }
}
