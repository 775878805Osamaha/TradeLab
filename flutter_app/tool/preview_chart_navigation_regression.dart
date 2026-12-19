/// Standalone deterministic Preview geometry witness. No Flutter engine,
/// provider access, Android motion claim or private history is involved.
import 'dart:convert';

import '../lib/chart/chart_viewport.dart';

void check(bool okay, String condition) {
  if (!okay) throw StateError(condition);
}

bool near(double a, double b) => (a - b).abs() < 1e-8;

List<int> visibleCentres(ChartViewport v, int count, double width) => [
  for (var i = 0; i < count; i++)
    if (v.chartX(index: i, candleCount: count, plotWidth: width) >= 0 &&
        v.chartX(index: i, candleCount: count, plotWidth: width) < width)
      i,
];

void main() {
  const view = ChartViewport(barWidth: 10, rightMarginBars: 2);
  const width = 256.0, count = 500;
  ChartViewport pan(double dx, {bool preview = false}) => view.pan(
    deltaX: dx,
    plotWidth: width,
    candleCount: count,
    retainLeadingHistory: preview,
  );

  final baseline = pan(20000);
  final candidate = pan(20000, preview: true);
  final before = visibleCentres(baseline, count, width);
  final after = visibleCentres(candidate, count, width);
  check(before.length < 5 && after.length >= 25, 'oldest pan must fill plot');
  check(after.first == 0, 'oldest verified bar remains reachable');
  check(
    near(candidate.chartX(index: 0, candleCount: count, plotWidth: width), 5),
    'left edge starts exactly at oldest cell',
  );
  check(pan(-20000) == pan(-20000, preview: true), 'future bound unchanged');
  check(pan(70) == pan(70, preview: true), 'normal pan unchanged');
  final atEdge = candidate.pan(
    deltaX: 100,
    plotWidth: width,
    candleCount: count,
    retainLeadingHistory: true,
  );
  check(atEdge == candidate, 'no new movement to drive an edge fling');

  final resized = candidate.retainHistoryAfterGeometryChange(
    plotWidth: 400,
    candleCount: count,
  );
  check(
    visibleCentres(resized, count, 400).length == 40 &&
        resized.barWidth == candidate.barWidth,
    'resize reclamps without changing zoom',
  );

  final ruler = candidate.dragTimeAxis(
    deltaX: -50,
    anchorX: 120,
    plotWidth: width,
    candleCount: count,
    retainLeadingHistory: true,
  );
  check(
    ruler.barWidth < candidate.barWidth &&
        near(
          ruler.chartX(index: 0, candleCount: count, plotWidth: width),
          ruler.barWidth / 2,
        ),
    'ruler zoom follows the same leading bound',
  );

  final pinch = ChartTouchGesture();
  ChartViewport update(ChartViewport v, double x, double zoom) => pinch.update(
    viewport: v,
    pointerCount: 2,
    focalX: x,
    scale: zoom,
    deltaX: 0,
    plotWidth: width,
    candleCount: count,
    retainLeadingHistory: true,
  );
  check(update(candidate, 100, 1) == candidate, 'pinch first sample rebases');
  final clamped = update(candidate, 150, 1);
  check(clamped == candidate, 'pinch pan at leading edge cannot reveal blank');
  final reversed = update(clamped, 140, 1);
  check(
    reversed.scrollBars < clamped.scrollBars,
    'reverse responds in one sample',
  );

  const short = 4;
  final limited = view.pan(
    deltaX: 20000,
    plotWidth: width,
    candleCount: short,
    retainLeadingHistory: true,
  );
  check(
    limited.scrollBars == 0 &&
        visibleCentres(limited, short, width).length == short,
    'short datasets show only available bars instead of manufacturing history',
  );
  const rotationWidth = 296.0, previousPageRows = 256, olderRows = 128;
  final previousPage = view.pan(
    deltaX: 20000,
    plotWidth: rotationWidth,
    candleCount: previousPageRows,
    retainLeadingHistory: true,
  );
  final rotatedPage = previousPage.afterVerifiedHistoryPrepend(
    plotWidth: rotationWidth,
    oldCount: previousPageRows,
    newCount: previousPageRows,
    prepended: olderRows,
  );
  for (var old = 0; old < 128; old++) {
    check(
      near(
        previousPage.chartX(
          index: old,
          candleCount: previousPageRows,
          plotWidth: rotationWidth,
        ),
        rotatedPage.chartX(
          index: old + olderRows,
          candleCount: previousPageRows,
          plotWidth: rotationWidth,
        ),
      ),
      'all 128 retained time anchors must preserve exact x',
    );
  }
  check(
    !rotatedPage.isNearLeadingHistory(
      plotWidth: rotationWidth,
      candleCount: previousPageRows,
      withinBars: 2,
    ),
    'a completed page must move the fetch edge away from the view',
  );
  print(
    jsonEncode({
      'scope': 'synthetic viewport geometry, not Android or TradingView parity',
      'verifiedSourceRows': count,
      'plotWidthDp': width,
      'oldestPanLegacyVisibleCenters': before.length,
      'oldestPanPreviewVisibleCenters': after.length,
      'oldestBarCenterDp': candidate.chartX(
        index: 0,
        candleCount: count,
        plotWidth: width,
      ),
      'resizedVisibleCenters': visibleCentres(resized, count, 400).length,
      'rulerZoomBarWidthDp': ruler.barWidth,
      'pinchReversesImmediately': true,
      'anchoredOverlapCentersAfterOlderPage': 128,
      'shortDatasetVisibleCenters': visibleCentres(
        limited,
        short,
        width,
      ).length,
    }),
  );
}
