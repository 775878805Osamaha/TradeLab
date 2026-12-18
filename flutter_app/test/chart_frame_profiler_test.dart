import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_frame_profiler.dart';

void main() {
  test('frame time percentiles never invent samples', () {
    expect(ChartFrameProfiler.percentileUs([1000, 2000, 8000, 4000], .5),
        4000);
    expect(ChartFrameProfiler.percentileUs([1000, 2000, 8000, 4000], .95),
        8000);
    expect(() => ChartFrameProfiler.percentileUs([], .95),
        throwsArgumentError);
    expect(() => ChartFrameProfiler.percentileUs([10], double.nan),
        throwsArgumentError);
    expect(() => ChartFrameProfiler.percentileUs([10], 1.1),
        throwsArgumentError);
  });

  test('stage budgets and end-to-end latency are independent metrics', () {
    final m = ChartFrameProfiler.summarize(
      buildUs: [4000, 9000, 17000],
      rasterUs: [6000, 3000, 18000],
      totalUs: [12000, 14000, 40000]);
    expect(m['count'], 3);
    expect(m['stageOver60HzBudget'], 1);
    expect(m['stageOver120HzBudget'], 2);
    expect(m['framesOver8ms'], 3);
    expect(m['buildP99Us'], 17000);
    expect(m['rasterP50Us'], 6000);
    expect(m['rasterP99Us'], 18000);
    expect(m['frameP50Us'], 14000);
    expect(m['frameP95Us'], 40000);
    expect(m['frameP99Us'], 40000);
    expect(() => ChartFrameProfiler.summarize(
      buildUs: [10], rasterUs: [], totalUs: [15]), throwsArgumentError);
  });

  test('primary painter trace identifies recording scope and runs exactly once', () {
    expect(ChartFrameProfiler.primaryPaintEvent,
        'TradeLab.Chart.PrimaryPaint.record');
    expect(ChartFrameProfiler.paintEvidence(
      sourceBars: 400, replay: true, chartKind: 'candles'), {
      'renderer': 'flutter_custom_painter',
      'metric': 'synchronous_display_list_recording',
      'sourceBarCount': 400,
      'replay': true,
      'chartKind': 'candles',
    });
    var paints = 0;
    ChartFrameProfiler.tracePrimaryPaint(() { paints++; },
      sourceBars: 400, replay: false, chartKind: 'candles');
    expect(paints, 1);
    final failure = StateError('paint failed');
    expect(() => ChartFrameProfiler.tracePrimaryPaint(() => throw failure,
      sourceBars: 400, replay: false, chartKind: 'candles'), throwsA(same(failure)));
  });

  test('profiler is opt-in by default in test and release', () {
    expect(ChartFrameProfiler.enabled, isFalse);
  });
}
