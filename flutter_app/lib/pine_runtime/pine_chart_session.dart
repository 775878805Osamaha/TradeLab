import '../chart/chart_viewport.dart';
import 'pine_chart_adapter.dart';
import 'pine_models.dart';
import 'pine_preview_controller.dart';
import 'pine_runtime_service.dart';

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
    // Send only the actual execution prefix. Cancel or failed requests cannot
    // publish a frame; the previously displayed chart need not be cleared.
    final result = await _preview.evaluate(
      symbol: symbol,
      timeframe: timeframe,
      supplied: executionBars,
      mode: mode,
      inputs: inputs,
      feeds: feeds,
    );
    return PineChartRun._(
      symbol,
      timeframe,
      result,
      List.unmodifiable(chartBars),
    );
  }

  /// Close this lane, not the application-owned worker pool.
  void close() => _preview.close();
}

/// Reproject after pan/zoom/axis changes without re-running Pine.
final class PineChartRun {
  PineChartRun._(this.symbol, this.timeframe, this.result, this.revealed);

  final String symbol, timeframe;
  final PineResult result;
  final List<PineChartCandle> revealed;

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
