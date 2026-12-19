import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, ProcessInfo;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Explicitly started, bounded, no-content sampling for the isolated preview.
/// Engine timings are not SurfaceFlinger presentation or input measurements.
class PinePreviewFrameSamples {
  PinePreviewFrameSamples({required this.startEpochUs, this.maxFrames = 40000})
      : assert(maxFrames > 0);

  final int startEpochUs;
  final int maxFrames;
  final _frames = <FrameTiming>[];
  int? stopEpochUs;
  bool _truncated = false;

  void add(List<FrameTiming> batch) {
    for (final timing in batch) {
      final finished = timing.timestampInMicroseconds(
        FramePhase.rasterFinishWallTime,
      );
      if (finished < startEpochUs ||
          (stopEpochUs != null && finished > stopEpochUs!)) {
        continue;
      }
      if (_frames.length == maxFrames) {
        _truncated = true;
        break;
      }
      _frames.add(timing);
    }
  }

  static int _pct(List<int> ordered, int percent) =>
      ordered[((ordered.length * percent + 99) ~/ 100) - 1];

  static Map<String, int>? _distribution(List<int> rows) {
    if (rows.isEmpty) return null;
    rows.sort();
    return {
      'p50': _pct(rows, 50),
      'p95': _pct(rows, 95),
      'p99': _pct(rows, 99),
      'max': rows.last,
    };
  }

  Map<String, Object?> report({
    required int durationUs,
    required bool stableWallClock,
  }) {
    if (!stableWallClock || _truncated || _frames.isEmpty) {
      return {
        'status': !stableWallClock
            ? 'unstable_clock'
            : _truncated
                ? 'sample_limit_reached'
                : 'no_engine_timings_received',
        'frame_count': _frames.length,
        'window_engine_fps': null,
        'build_us': null,
        'raster_us': null,
        'total_span_us': null,
        'slow_frames': null,
      };
    }
    final build = <int>[];
    final raster = <int>[];
    final total = <int>[];
    for (final frame in _frames) {
      build.add(frame.buildDuration.inMicroseconds);
      raster.add(frame.rasterDuration.inMicroseconds);
      total.add(frame.totalSpan.inMicroseconds);
    }
    Map<String, int> atBudget(int hz) {
      var buildOver = 0;
      var rasterOver = 0;
      var stageOver = 0;
      var totalOver = 0;
      for (var i = 0; i < build.length; i++) {
        final slowBuild = build[i] * hz > Duration.microsecondsPerSecond;
        final slowRaster = raster[i] * hz > Duration.microsecondsPerSecond;
        if (slowBuild) buildOver++;
        if (slowRaster) rasterOver++;
        if (slowBuild || slowRaster) stageOver++;
        if (total[i] * hz > Duration.microsecondsPerSecond) totalOver++;
      }
      return {
        'build_over': buildOver,
        'raster_over': rasterOver,
        'either_stage_over': stageOver,
        'total_span_over': totalOver,
      };
    }

    // Count stage overruns before distribution sorting changes row alignment.
    final slow = {'60hz': atBudget(60), '120hz': atBudget(120)};
    return {
      'status': 'measured',
      'frame_count': _frames.length,
      'window_engine_fps': durationUs > 0
          ? _frames.length * Duration.microsecondsPerSecond / durationUs
          : null,
      'build_us': _distribution(build),
      'raster_us': _distribution(raster),
      'total_span_us': _distribution(total),
      'slow_frames': slow,
    };
  }
}

/// Android Window/thermal metrics are a separate, explicitly scoped
/// supplement to Flutter timings. Missing host support must not block either
/// the existing export or the UI.
class PinePreviewNativeDiagnostics {
  const PinePreviewNativeDiagnostics({
    this.channel = const MethodChannel('tradelab.engineering33'),
  });

  final MethodChannel channel;
  static const timeout = Duration(seconds: 2);

  Future<String?> start() async {
    final pending = channel.invokeMethod<String>('startNativeDiagnostics');
    try {
      return await pending.timeout(timeout);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      // Retire a late-started listener without making a newer session stop.
      unawaited(
        pending.then<void>(
          (token) => cancel(Future.value(token)),
          onError: (Object _) {},
        ),
      );
      return null;
    }
  }

  Future<Map<String, Object?>> finish(Future<String?>? started) async {
    final token = await started;
    if (token == null) return unavailable;
    try {
      final report = await channel
          .invokeMapMethod<String, Object?>('stopNativeDiagnostics', token)
          .timeout(timeout);
      if (report == null) return unavailable;
      // Forward schema-known scalar fields only. Never export identifiers,
      // arbitrary native data, or timestamp-correlatable individual frames.
      final window = report['android_window_frames'];
      final thermal = report['thermal'];
      if (window is! Map<Object?, Object?> ||
          thermal is! Map<Object?, Object?>) {
        return unavailable;
      }
      const windows = ['sampled', 'partial', 'no_window_frame_samples'];
      const reasons = ['requested', 'native_time_limit', 'window_focus_lost'];
      if (!windows.contains(window['status']) ||
          !reasons.contains(window['stop_reason'])) return unavailable;

      int? measure(Object? value) => value is int && value >= 0 ? value : null;
      final totals = window['total_us'];
      final thermalStart = measure(thermal['start_status_code']);
      final thermalEnd = measure(thermal['end_status_code']);
      final thermalRawCounts = thermal['periodic_status_counts'];
      final thermalCount = measure(thermal['periodic_status_sample_count']);
      final thermalBins =
          thermalRawCounts is List && thermalRawCounts.length == 7
              ? thermalRawCounts.map(measure).toList(growable: false)
              : null;
      final thermalValidated = thermalBins != null &&
              thermalBins.every((n) => n != null && n <= 63) &&
              thermalCount != null &&
              thermalCount <= 63 &&
              thermalBins.fold<int>(0, (sum, n) => sum + n!) == thermalCount
          ? thermalBins.cast<int>()
          : null;
      const counts = [
        'window_us',
        'sample_count',
        'ignored_first_draw_frames',
        'invalid_duration_reports',
        'callback_reports_missed',
        'omitted_after_sample_cap',
        'deadline_sample_count',
        'duration_not_below_deadline',
      ];
      return {
        'android_window_frames': {
          'scope': 'android_hwui_window_callback_receipt',
          'status': window['status'],
          'stop_reason': window['stop_reason'],
          for (final key in counts) key: measure(window[key]),
          'total_us': {
            for (final key in ['p50', 'p95', 'p99', 'max'])
              key: measure(totals is Map ? totals[key] : null),
          },
        },
        'android_main_process_cpu': _scopedCpu(
          report['android_main_process_cpu'],
          measure(window['window_us']),
        ),
        'android_main_process_pss': _scopedPss(
          report['android_main_process_pss'],
        ),
        'android_touch_arrival': _scopedTouchArrival(
          report['android_touch_arrival'],
        ),
        'thermal': {
          'scope': 'android_thermal_status_not_temperature',
          'status': thermalStart != null &&
                  thermalEnd != null &&
                  thermalStart <= 6 &&
                  thermalEnd <= 6
              ? 'sampled_endpoints'
              : 'unavailable',
          'start_status_code':
              thermalStart != null && thermalStart <= 6 ? thermalStart : null,
          'end_status_code':
              thermalEnd != null && thermalEnd <= 6 ? thermalEnd : null,
          if (thermalValidated != null) ...{
            'periodic_status_sample_count': thermalCount,
            'periodic_status_counts': thermalValidated,
            'periodic_peak_status_code': thermalCount == 0
                ? null
                : thermalValidated.lastIndexWhere((n) => n > 0),
          },
        },
      };
    } on PlatformException {
      return unavailable;
    } on MissingPluginException {
      return unavailable;
    } on TimeoutException {
      unawaited(cancel(started));
      return unavailable;
    }
  }

  static Map<String, Object?> _scopedCpu(Object? raw, int? wallUs) {
    const scope = 'android_main_process_cpu_time_not_utilization';
    // CPU millis aggregate threads, so values above wall time are legitimate.
    // This sanity bound is not a core-count estimate or a utilization measure.
    final duration =
        raw is Map && raw['scope'] == scope ? raw['duration_ms'] : null;
    final valid = duration is int &&
        wallUs != null &&
        wallUs > 0 &&
        wallUs <= 126000000 &&
        duration >= 0 &&
        duration <= (wallUs ~/ 1000 + 2) * 256;
    return {
      'scope': scope,
      'status': valid ? 'sampled_endpoints' : 'unavailable',
      'duration_ms': valid ? duration : null,
    };
  }

  static Map<String, Object?> _scopedPss(Object? raw) {
    const scope = 'android_main_process_pss_sampling';
    const missing = {'scope': scope, 'status': 'unavailable'};
    if (raw is! Map ||
        raw['scope'] != scope ||
        raw['nominal_interval_ms'] != 2000) {
      return missing;
    }
    final attempts = raw['attempt_count'];
    final samples = raw['sample_count'];
    final peak = raw['sampled_peak_bytes'];
    final last = raw['last_sample_bytes'];
    if (attempts is! int ||
        attempts < 0 ||
        attempts > 63 ||
        samples is! int ||
        samples < 0 ||
        samples > attempts ||
        (samples == 0
            ? peak != null || last != null
            : peak is! int ||
                last is! int ||
                last <= 0 ||
                last > peak ||
                peak % 1024 != 0 ||
                last % 1024 != 0)) {
      return missing;
    }
    return {
      'scope': scope,
      'status': samples == 0
          ? 'unavailable'
          : samples == attempts
              ? 'sampled'
              : 'partial',
      'attempt_count': attempts,
      'sample_count': samples,
      'nominal_interval_ms': 2000,
      'sampled_peak_bytes': peak,
      'last_sample_bytes': last,
    };
  }

  static Map<String, Object?> _scopedTouchArrival(Object? raw) {
    const scope = 'android_finger_down_to_activity_dispatch_not_present';
    const missing = {'scope': scope, 'status': 'unavailable'};
    if (raw is! Map || raw['scope'] != scope) return missing;
    final count = raw['sample_count'];
    final invalid = raw['invalid_clock_samples'];
    final omitted = raw['omitted_after_sample_cap'];
    if (count is! int ||
        count < 0 ||
        count > 2048 ||
        invalid is! int ||
        invalid < 0 ||
        omitted is! int ||
        omitted < 0) {
      return missing;
    }
    final complete = count > 0 && invalid == 0 && omitted == 0;
    final source = raw['latency_ms'];
    int? latency(String key, int minimum) {
      final value = source is Map ? source[key] : null;
      return complete &&
              count >= minimum &&
              value is int &&
              value >= 0 &&
              value <= 125000
          ? value
          : null;
    }

    final p50 = latency('p50', 1);
    final p95 = latency('p95', 20);
    final p99 = latency('p99', 100);
    final max = latency('max', 1);
    if (complete &&
        (p50 == null ||
            max == null ||
            p50 > max ||
            (count >= 20 && (p95 == null || p95 < p50 || p95 > max)) ||
            (count >= 100 &&
                (p99 == null || p95 == null || p99 < p95 || p99 > max)))) {
      return missing;
    }
    return {
      'scope': scope,
      'status': complete
          ? 'sampled'
          : count > 0
              ? 'partial'
              : 'unavailable',
      'sample_count': count,
      'invalid_clock_samples': invalid,
      'omitted_after_sample_cap': omitted,
      'latency_ms': {'p50': p50, 'p95': p95, 'p99': p99, 'max': max},
    };
  }

  Future<void> cancel(Future<String?>? started) async {
    final token = await started;
    if (token == null) return;
    try {
      await channel
          .invokeMethod<void>('cancelNativeDiagnostics', token)
          .timeout(timeout);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    } on TimeoutException {
      return;
    }
  }

  static const unavailable = <String, Object?>{
    'android_window_frames': {'status': 'unavailable'},
    'android_main_process_pss': {'status': 'unavailable'},
    'android_main_process_cpu': {'status': 'unavailable', 'duration_ms': null},
    'android_touch_arrival': {'status': 'unavailable'},
    'thermal': {'status': 'unavailable'},
  };
}

/// Mount only in the isolated preview. Nothing is logged, saved to disk,
/// uploaded, or sampled until the user starts an explicit session.
class PinePreviewDiagnosticsPanel extends StatefulWidget {
  const PinePreviewDiagnosticsPanel({
    super.key,
    this.onRecording,
    this.operationReport,
  });

  final ValueChanged<bool>? onRecording;
  final Map<String, Object?> Function()? operationReport;

  @override
  State<PinePreviewDiagnosticsPanel> createState() =>
      _PinePreviewDiagnosticsPanelState();
}

class _PinePreviewDiagnosticsPanelState
    extends State<PinePreviewDiagnosticsPanel> with WidgetsBindingObserver {
  static const _maxDuration = Duration(minutes: 2);
  // Flutter profile/release reports timings in batches. Wait briefly for
  // pending samples without counting frames completed after Stop.
  static const _deliveryGrace = Duration(milliseconds: 1600);
  PinePreviewFrameSamples? _samples;
  final _watch = Stopwatch();
  Timer? _rssTimer;
  Timer? _deadline;
  Timer? _finishTimer;
  int _rssCount = 0;
  int _rssPeak = 0;
  Map<String, Object?>? _report;
  var _status = 'Ready';
  var _draining = false;
  final _native = const PinePreviewNativeDiagnostics();
  Future<String?>? _nativeSession;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _sampleRss() {
    try {
      final bytes = ProcessInfo.currentRss;
      if (bytes <= 0) return;
      _rssCount++;
      if (bytes > _rssPeak) _rssPeak = bytes;
    } on UnsupportedError {
      // Report unavailable instead of a fabricated zero.
    }
  }

  void _receive(List<FrameTiming> timings) => _samples?.add(timings);

  void _start() {
    if (_samples != null) return;
    setState(() {
      _samples = PinePreviewFrameSamples(
        startEpochUs: DateTime.now().microsecondsSinceEpoch,
      );
      _report = null;
      _status = 'Recording';
      _rssCount = 0;
      _rssPeak = 0;
      _watch
        ..reset()
        ..start();
    });
    _sampleRss();
    if (Platform.isAndroid) _nativeSession = _native.start();
    widget.onRecording?.call(true);
    SchedulerBinding.instance.addTimingsCallback(_receive);
    _rssTimer = Timer.periodic(const Duration(seconds: 1), (_) => _sampleRss());
    _deadline = Timer(_maxDuration, () => _stop('time_limit'));
  }

  void _stop(String reason) {
    final samples = _samples;
    if (samples == null || _draining) return;
    final stopEpochUs = DateTime.now().microsecondsSinceEpoch;
    samples.stopEpochUs = stopEpochUs;
    _watch.stop();
    _rssTimer?.cancel();
    _deadline?.cancel();
    _sampleRss();
    widget.onRecording?.call(false);
    final operations = widget.operationReport?.call();
    final durationUs = _watch.elapsedMicroseconds;
    final wallDeltaUs = stopEpochUs - samples.startEpochUs;
    final stableClock = (wallDeltaUs - durationUs).abs() <= 100000;
    setState(() {
      _draining = true;
      _status = 'Finalizing';
    });
    final capturedNativeSession = _nativeSession;
    final nativeReport =
        Platform.isAndroid ? _native.finish(capturedNativeSession) : null;
    _finishTimer = Timer(_deliveryGrace, () async {
      if (!mounted) return;
      SchedulerBinding.instance.removeTimingsCallback(_receive);
      final androidReport = await nativeReport;
      if (!mounted) return;
      _nativeSession = null;
      final thermal = androidReport?['thermal'];
      final hasThermal = thermal is Map &&
          (thermal['status'] == 'sampled_endpoints' ||
              (thermal['periodic_status_sample_count'] as int? ?? 0) > 0);
      setState(() {
        _report = {
          'schema': 'tradelab.preview.diagnostics.v1',
          'os': Platform.operatingSystem,
          'flutter_mode': kProfileMode
              ? 'profile'
              : kReleaseMode
                  ? 'release'
                  : 'debug',
          'stop_reason': reason,
          'window_us': durationUs,
          'engine_frames': samples.report(
            durationUs: durationUs,
            stableWallClock: stableClock,
          ),
          'memory': {
            'sampled_main_process_rss_peak_bytes':
                _rssCount == 0 ? null : _rssPeak,
            'sample_count': _rssCount,
            'nominal_interval_ms': 1000,
            'worker_rss_bytes': null,
          },
          if (androidReport != null) ...androidReport,
          'presentation': {
            'display_presented_fps': null,
            'dropped_frames': null,
            'touch_to_present_us': null,
          },
          if (operations != null) 'operations': operations,
          'unavailable': [
            'display_presented_fps',
            'dropped_or_presented_frames',
            'touch_to_present_us',
            if (!hasThermal) 'thermal_state',
          ],
        };
        _samples = null;
        _draining = false;
        _status = kDebugMode ? 'Collected (debug only)' : 'Collected';
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stop('app_left_foreground');
  }

  Future<void> _copy() async {
    if (_report == null) return;
    final data = const JsonEncoder.withIndent('  ').convert(_report);
    try {
      await Clipboard.setData(ClipboardData(text: data));
      if (mounted) setState(() => _status = 'Copied JSON');
    } on PlatformException {
      if (mounted) setState(() => _status = 'Clipboard unavailable');
    }
  }

  @override
  void dispose() {
    widget.onRecording?.call(false);
    WidgetsBinding.instance.removeObserver(this);
    if (_samples != null) {
      SchedulerBinding.instance.removeTimingsCallback(_receive);
    }
    unawaited(_native.cancel(_nativeSession));
    _nativeSession = null;
    _deadline?.cancel();
    _rssTimer?.cancel();
    _finishTimer?.cancel();
    _watch.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(_status, semanticsLabel: 'Performance recording: $_status'),
            TextButton(
              onPressed: _draining
                  ? null
                  : _samples == null
                      ? _start
                      : () => _stop('user'),
              child:
                  Text(_samples == null ? 'Record frames' : 'Stop recording'),
            ),
            if (_report != null)
              TextButton(
                onPressed: _copy,
                child: const Text('Copy diagnostic JSON'),
              ),
          ],
        ),
      );
}
