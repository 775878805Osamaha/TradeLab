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
    expect(m['frameP95Us'], 40000);
    expect(() => ChartFrameProfiler.summarize(
      buildUs: [10], rasterUs: [], totalUs: [15]), throwsArgumentError);
  });

  test('profiler is opt-in by default in test and release', () {
    expect(ChartFrameProfiler.enabled, isFalse);
  });
}
