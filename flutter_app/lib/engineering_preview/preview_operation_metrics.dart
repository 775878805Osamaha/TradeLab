import '../pine_runtime/pine_replay_playback.dart';

/// Bounded local timings: only durations/counters, never a script, cursor,
/// symbol, market value, file path, device identifier or error string.
final class PreviewOperationMetrics {
  bool _active = false;
  int _scope = 0;
  final _recordingSpan = Stopwatch();
  final _rows = <String, List<int>>{};
  final _failures = <String, int>{};
  final _dropped = <String, int>{};

  void setRecording(bool value) {
    if (value) {
      _rows.clear();
      _failures.clear();
      _dropped.clear();
      _scope++;
      _recordingSpan..reset()..start();
    } else {
      _recordingSpan.stop();
    }
    _active = value;
  }

  Future<T> measure<T>(String kind, Future<T> Function() work) async {
    if (!_active) return work();
    final scope = _scope;
    final clock = Stopwatch()..start();
    try {
      final result = await work();
      if (_active && _scope == scope) {
        _observe(kind, clock.elapsedMicroseconds);
      }
      return result;
    } catch (_) {
      if (_active && _scope == scope) {
        _failures.update(kind, (x) => x + 1, ifAbsent: () => 1);
      }
      rethrow;
    }
  }

  void _observe(String kind, int us) {
    final rows = _rows.putIfAbsent(kind, () => []);
    if (rows.length < 1024) {
      rows.add(us);
    } else {
      _dropped.update(kind, (x) => x + 1, ifAbsent: () => 1);
    }
  }

  /// A broken or stale feed has recovered only after a fresh post-sync tick.
  /// First connections and REST snapshot latency are never entered here.
  void recordBinanceSequenceRecovery(int milliseconds) {
    if (_active && milliseconds >= 0 && milliseconds <= 125000 &&
        milliseconds * 1000 <= _recordingSpan.elapsedMicroseconds) {
      _observe('binance_sequence_recovery', milliseconds * 1000);
    }
  }

  Map<String, Object?> snapshot() => {
    'clock': 'dart_monotonic_wall_us',
    for (final key in {..._rows.keys, ..._failures.keys}) key: _summarize(key),
    if (!_rows.containsKey('binance_sequence_recovery'))
      'binance_sequence_recovery': null,
  };

  Map<String, Object?> _summarize(String key) {
    final values = [...?_rows[key]]..sort();
    int? percentile(int p) =>
        values.isEmpty ? null : values[(values.length * p + 99) ~/ 100 - 1];
    return {
      'completed': values.length,
      'errors_or_cancelled': _failures[key] ?? 0,
      'omitted_after_sample_cap': _dropped[key] ?? 0,
      'p50': percentile(50),
      'p95': percentile(95),
      'p99': percentile(99),
      'max': values.isEmpty ? null : values.last,
      'at_least_one_second': values.where((v) => v >= 1000000).length,
    };
  }
}

final class PreviewMeasuredReplay
    implements PineReplayPlaybackWorker, PineReplayPreparedFrameWorker {
  PreviewMeasuredReplay(this.worker, this.metrics);
  final PineReplayPlaybackWorker worker;
  final PreviewOperationMetrics metrics;

  @override
  Future<Map<String, Object?>> seek(int cursor) =>
      metrics.measure('replay_seek', () => worker.seek(cursor));

  @override
  Future<PineReplayPlaybackFrame> seekFrame(int cursor, int length) =>
      metrics.measure('replay_seek_frame', () async {
        final original = worker;
        if (original is PineReplayPreparedFrameWorker) {
          return (original as PineReplayPreparedFrameWorker).seekFrame(
            cursor,
            length,
          );
        }
        return PineReplayPlaybackFrame.fromReply(
          cursor,
          length,
          await original.seek(cursor),
        );
      });

  @override
  Future<void> dispose() => worker.dispose();
}
