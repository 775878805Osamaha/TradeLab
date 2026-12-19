// Platform-gated Preview adapter; no Flutter or native job ownership here.
import 'pine_embedded_replay.dart';
import 'src/native_backtest_control.dart';

enum PreviewHostPause {
  unavailable,
  running,
  requestingPause,
  paused,
  requestingResume,
}

abstract interface class PreviewHostBacktestControl {
  PreviewHostPause get pause;
  Future<Map<String, Object?>> get result;
  bool requestPause(bool paused);
}

/// Returns null without enqueuing on Android or an ordinary ABI 1 host.
PreviewHostBacktestControl? startPreviewHostBacktest(
  PineEmbeddedReplay worker,
  Map<String, Object?> series, {
  required String source,
  required Map<String, Object?> inputs,
  required void Function(int) onProcessed,
}) {
  final owned = worker.startControlledDeepBacktest(
    series,
    source: source,
    inputs: inputs,
    onProcessed: onProcessed,
  );
  return owned == null ? null : _PreviewHostControl(owned);
}

final class _PreviewHostControl implements PreviewHostBacktestControl {
  _PreviewHostControl(this._owned);
  final PineEmbeddedControlledBacktest _owned;

  @override
  PreviewHostPause get pause => switch (_owned.state.pause) {
    NativeBacktestPauseState.unavailable => PreviewHostPause.unavailable,
    NativeBacktestPauseState.running => PreviewHostPause.running,
    NativeBacktestPauseState.pauseRequested => PreviewHostPause.requestingPause,
    NativeBacktestPauseState.paused => PreviewHostPause.paused,
    NativeBacktestPauseState.resumeRequested =>
      PreviewHostPause.requestingResume,
  };

  @override
  Future<Map<String, Object?>> get result => _owned.result;

  @override
  bool requestPause(bool paused) {
    final expected = paused
        ? PreviewHostPause.running
        : PreviewHostPause.paused;
    return pause == expected && _owned.requestPause(paused);
  }
}
