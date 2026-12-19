import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Optional real-device performance samples; disabled in all normal builds.
/// Enable only for a measured session with:
/// flutter run --profile --dart-define=TRADELAB_PROFILE_CHART=true
class ChartFrameProfiler {
  static const enabled = bool.fromEnvironment(
      'TRADELAB_PROFILE_CHART', defaultValue: false);
  static const sampleSize = 120;

  static const primaryPaintEvent = 'TradeLab.Chart.PrimaryPaint.record';

  /// Workload metadata only. It does not identify the market or claim FPS.
  static Map<String, Object> paintEvidence({
    required int sourceBars,
    required bool replay,
    required String chartKind,
  }) => {
    'renderer': 'flutter_custom_painter',
    'metric': 'synchronous_display_list_recording',
    'sourceBarCount': sourceBars,
    'replay': replay,
    'chartKind': chartKind,
  };

  /// CPU-side recording only; engine raster and display presentation are
  /// separate stages. This opt-in event is captured by the chart device trace.
  static void tracePrimaryPaint(void Function() paint, {
    required int sourceBars,
    required bool replay,
    required String chartKind,
  }) => Timeline.timeSync(primaryPaintEvent, paint, arguments: paintEvidence(
    sourceBars: sourceBars, replay: replay, chartKind: chartKind));


  final List<int> _buildUs = [];
  final List<int> _rasterUs = [];
  final List<int> _totalUs = [];
  bool _attached = false;

  static int percentileUs(List<int> measurements, double percentile) {
    if (measurements.isEmpty || !percentile.isFinite ||
        percentile < 0 || percentile > 1) {
      throw ArgumentError('Expected samples and percentile in [0, 1].');
    }
    final ordered = List<int>.of(measurements)..sort();
    final index = ((ordered.length - 1) * percentile).ceil();
    return ordered[index];
  }

  /// Pipeline stage overruns estimate missed frame budgets; end-to-end
  /// latency is a distinct metric because build and raster are pipelined.
  static Map<String, int> summarize({required List<int> buildUs,
      required List<int> rasterUs, required List<int> totalUs}) {
    if (buildUs.isEmpty || buildUs.length != rasterUs.length ||
        buildUs.length != totalUs.length ||
        [...buildUs, ...rasterUs, ...totalUs].any((v) => v < 0)) {
      throw ArgumentError('Expected aligned nonnegative engine timing samples.');
    }
    int overBudget(int budget) {
      var count = 0;
      for (var i = 0; i < buildUs.length; i++) {
        if (buildUs[i] > budget || rasterUs[i] > budget) count++;
      }
      return count;
    }
    return {
      'count': buildUs.length,
      'buildP50Us': percentileUs(buildUs, .50),
      'buildP95Us': percentileUs(buildUs, .95),
      'buildP99Us': percentileUs(buildUs, .99),
      'rasterP50Us': percentileUs(rasterUs, .50),
      'rasterP95Us': percentileUs(rasterUs, .95),
      'rasterP99Us': percentileUs(rasterUs, .99),
      'frameP50Us': percentileUs(totalUs, .50),
      'frameP95Us': percentileUs(totalUs, .95),
      'frameP99Us': percentileUs(totalUs, .99),
      'stageOver60HzBudget': overBudget(16667),
      'stageOver120HzBudget': overBudget(8333),
      'framesOver16ms': totalUs.where((v) => v > 16667).length,
      'framesOver8ms': totalUs.where((v) => v > 8333).length,
    };
  }

  void attach() {
    if (!enabled || _attached) return;
    SchedulerBinding.instance.addTimingsCallback(_collect);
    _attached = true;
  }

  void detach() {
    if (!_attached) return;
    SchedulerBinding.instance.removeTimingsCallback(_collect);
    _attached = false;
  }

  void _collect(List<FrameTiming> timings) {
    for (final frame in timings) {
      _buildUs.add(frame.buildDuration.inMicroseconds);
      _rasterUs.add(frame.rasterDuration.inMicroseconds);
      _totalUs.add(frame.totalSpan.inMicroseconds);
      if (_totalUs.length >= sampleSize) {
        final metrics = {
          'source': '${defaultTargetPlatform.name}-flutter-frame-timing',
          'scope': 'application_scheduler_not_display_fps',
          ...summarize(buildUs: _buildUs, rasterUs: _rasterUs, totalUs: _totalUs),
        };
        // No token/account/price history leaves the device.
        debugPrint('TRADELAB_CHART_FRAME_METRICS ${jsonEncode(metrics)}');
        _buildUs.clear();
        _rasterUs.clear();
        _totalUs.clear();
      }
    }
  }
}
