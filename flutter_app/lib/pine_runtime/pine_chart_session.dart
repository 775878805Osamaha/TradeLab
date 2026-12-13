import '../chart/chart_viewport.dart';
import 'pine_chart_adapter.dart';
import 'pine_models.dart';
import 'pine_preview_controller.dart';
import 'pine_runtime_service.dart';

/// Size of the owner-selected document, not an authorization to run it in
/// full. The existing worker and event limits still govern actual input.
typedef PineRunCoverage = ({int chartRows, int companionRows});

/// One explicitly mounted indicator or backtest chart lane. Multiple lanes
/// share the existing pool but have independent failure and invalidation paths.
final class PineChartSession {
  PineChartSession(PineRuntimeService service, String script)
    : _preview = PinePreviewController(service, script);

  final PinePreviewController _preview;

  void setSource(String script) => _preview.setSource(script);

  Future<PineChartRun> evaluate({
    required String symbol,
    required String timeframe,
    required List<PineChartCandle> supplied,
    PineMode mode = PineMode.historical,
    int? cursorExclusive,
    Map<String, Object> inputs = const {},
    Iterable<PineFeed> feeds = const [],
    PineRunCoverage? ownerCoverage,
  }) async {
    final edge = cursorExclusive ?? supplied.length;
    if (edge < 1 ||
        edge > supplied.length ||
        edge > 256 ||
        cursorExclusive != null && mode != PineMode.replay) {
      throw ArgumentError(
        'Invalid chart preview event prefix (up to 256 updates)',
      );
    }
    final chartBars = <PineChartCandle>[];
    final executionBars = <PineBar>[];
    for (final row in supplied.take(edge)) {
      executionBars.add(row.toPineBar());
      if (chartBars.isNotEmpty && chartBars.last.openUtcMs == row.openUtcMs) {
        final old = chartBars.last;
        if (mode != PineMode.realtime ||
            old.confirmed ||
            row.closeUtcMs != old.closeUtcMs) {
          throw const FormatException('Duplicate committed chart candle');
        }
        chartBars[chartBars.length - 1] = row;
      } else {
        if (chartBars.isNotEmpty &&
            (!chartBars.last.confirmed ||
                chartBars.last.closeUtcMs > row.openUtcMs)) {
          throw const FormatException('Chart candle overlaps its predecessor');
        }
        chartBars.add(row);
      }
    }
    final ownedInputs = Map<String, Object>.unmodifiable(inputs);
    final ownedFeeds = List<PineFeed>.unmodifiable(feeds);
    final companionRows = ownedFeeds.fold<int>(0, (n, feed) => n + feed.bars.length);
    if (ownerCoverage != null &&
        (ownerCoverage.chartRows < edge ||
            ownerCoverage.companionRows < companionRows)) {
      throw ArgumentError('Declared owner scope is smaller than its admitted input');
    }
    // Send only the actual execution prefix. Cancel or failed requests cannot
    // publish a frame; the previously displayed chart need not be cleared.
    final result = await _preview.evaluate(
      symbol: symbol,
      timeframe: timeframe,
      supplied: executionBars,
      mode: mode,
      inputs: ownedInputs,
      feeds: ownedFeeds,
    );
    return PineChartRun._(
      symbol,
      timeframe,
      result,
      List.unmodifiable(chartBars),
      ownedInputs,
      [for (final feed in ownedFeeds) WeakReference(feed)],
      companionRows,
      ownerCoverage,
    );
  }

  /// Close this lane, not the application-owned worker pool.
  void close() => _preview.close();
}

/// Reproject after pan/zoom/axis changes without re-running Pine.
final class PineChartRun {
  PineChartRun._(
    this.symbol, this.timeframe, this.result, this.revealed,
    this._inputs, this._feeds, this.companionRows, this.ownerCoverage,
  );

  final String symbol, timeframe;
  final PineResult result;
  final List<PineChartCandle> revealed;
  final Map<String, Object> _inputs;
  final List<WeakReference<PineFeed>> _feeds;
  final int companionRows;
  final PineRunCoverage? ownerCoverage;

  /// Script bytes alone do not bind a broker receipt to its input controls.
  /// Preserve Pine's scalar type differences and signed zero across a run.
  bool matchesInputs(Map<String, Object> expected) {
    if (_inputs.length != expected.length) return false;
    for (final entry in _inputs.entries) {
      final actual = entry.value;
      final wanted = expected[entry.key];
      if (wanted == null || wanted.runtimeType != actual.runtimeType ||
          wanted != actual ||
          (actual is double && wanted is double && actual == 0 &&
              wanted.isNegative != actual.isNegative)) {
        return false;
      }
    }
    return true;
  }

  /// Bind to the exact frozen companion envelope that was supplied to the
  /// worker, without keeping its potentially large candle graph solely for
  /// a receipt. A retired or replaced envelope does not match.
  bool matchesFeeds(List<PineFeed> expected) {
    if (_feeds.length != expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (!identical(_feeds[i].target, expected[i])) return false;
    }
    return true;
  }

  PineChartFrame project(
    ChartViewport viewport,
    ChartPriceScale priceScale,
    double plotWidth,
  ) => PineChartFrame.project(
    result: result,
    revealed: revealed,
    viewport: viewport,
    priceScale: priceScale,
    plotWidth: plotWidth,
  );
}
