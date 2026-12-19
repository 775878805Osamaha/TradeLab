import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_embedded_index_report.dart';
import '../pine_runtime/pine_replay_playback.dart';

/// Exact, immutable market fixture for the Preview's price-only Replay.
/// No Pine execution, worker credentials, synthetic prices or extra requests.
final class Preview34ClosedBarReplay implements PineReplayPlaybackWorker {
  Preview34ClosedBarReplay(Iterable<PineChartCandle> source)
      : _candles = List<PineChartCandle>.unmodifiable(source) {
    if (_candles.isEmpty || _candles.length > pineEmbeddedMaxRows) {
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.input);
    }
    for (var index = 0; index < _candles.length; index++) {
      final bar = _candles[index];
      if (!bar.confirmed ||
          (index > 0 && _candles[index - 1].closeUtcMs > bar.openUtcMs)) {
        throw const PineReplayPlaybackFailure(PineReplayFailureStage.input);
      }
      try {
        bar.toPineBar();
      } on Object {
        throw const PineReplayPlaybackFailure(PineReplayFailureStage.input);
      }
    }
  }

  final List<PineChartCandle> _candles;
  bool _closed = false;

  List<PineChartCandle> prefix(int cursor) =>
      List<PineChartCandle>.unmodifiable(_candles.getRange(0, cursor));

  @override
  Future<Map<String, Object?>> seek(int cursor) async {
    if (_closed || cursor < 0 || cursor > _candles.length) {
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.executeSeek);
    }
    return {
      'ok': true,
      'cursor': cursor,
      'length': _candles.length,
      'frame': <String, Object?>{
        'cursor': cursor,
        'time_close': cursor == 0 ? null : _candles[cursor - 1].closeUtcMs,
      },
      'drawings': <String, Object?>{},
    };
  }

  @override
  Future<void> dispose() async {
    _closed = true;
  }
}
