import 'pine_models.dart';
import 'pine_runtime_service.dart';

/// Opt-in binding for an editor or preview panel, not the production chart.
/// Positions are relative to the supplied immutable prefix, never wall time.
final class PinePreviewController {
  PinePreviewController(this.service, String initialSource)
    : _source = initialSource;

  final PineRuntimeService service;
  String _source;
  int _generation = 0;
  PineJob? _job;
  bool _closed = false;

  void setSource(String text) {
    if (_closed) throw StateError('Editor is closed');
    if (_source == text) return;
    _source = text;
    _generation++;
    _job?.cancel();
  }

  /// Evaluates an offline chart prefix. No suffix after the cursor is sent to
  /// the engine, so Replay does not accidentally ingest its future bars.
  Future<PineResult> evaluate({
    required String symbol,
    required String timeframe,
    required List<PineBar> supplied,
    PineMode mode = PineMode.historical,
    PineResponseMode response = PineResponseMode.events,
    int? cursorExclusive,
    Map<String, Object> inputs = const {},
    Iterable<PineFeed> feeds = const [],
  }) async {
    if (_closed) throw StateError('Editor is closed');
    final edge = cursorExclusive ?? supplied.length;
    if (edge < 1 || edge > supplied.length) {
      throw RangeError.range(edge, 1, supplied.length, 'cursorExclusive');
    }
    if (cursorExclusive != null && mode != PineMode.replay) {
      throw ArgumentError('An explicit cursor requires Replay mode');
    }
    final closeEdge = supplied[edge - 1].closeUtcMs;
    final boundFeeds = <PineFeed>[];
    for (final feed in feeds) {
      final sealed = feed.bars
          .where((bar) => bar.closeUtcMs <= closeEdge)
          .toList();
      if (sealed.isNotEmpty) {
        boundFeeds.add(
          PineFeed(
            symbol: feed.symbol,
            timeframe: feed.timeframe,
            bars: sealed,
          ),
        );
      }
    }
    final request = PineRequest(
      script: _source,
      symbol: symbol,
      timeframe: timeframe,
      bars: supplied.take(edge),
      mode: mode,
      response: response,
      inputs: inputs,
      feeds: boundFeeds,
    );
    final version = ++_generation;
    _job?.cancel();
    final run = service.submit(request);
    _job = run;
    try {
      final result = await run.result;
      if (version != _generation || _closed) throw const PineCancelled();
      return result;
    } finally {
      if (identical(_job, run)) _job = null;
    }
  }

  /// Does not close the app-owned shared service, which other editors may use.
  void close() {
    if (_closed) return;
    _closed = true;
    _generation++;
    _job?.cancel();
  }
}
