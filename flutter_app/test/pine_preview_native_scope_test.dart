import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_preview_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('preview.scope.test');

  Map<String, Object?> scientificReport() => {
        'android_window_frames': {
          'status': 'sampled',
          'stop_reason': 'window_focus_lost',
          'window_us': 100000,
        },
        'thermal': {
          'start_status_code': 0,
          'end_status_code': 1,
          'periodic_status_sample_count': 3,
          'periodic_status_counts': [1, 0, 0, 2, 0, 0, 0],
          'periodic_peak_status_code': 99,
          'timestamp': 123,
        },
        'android_main_process_cpu': {
          'scope': 'android_main_process_cpu_time_not_utilization',
          'duration_ms': 125,
          'pid': 123,
          'account': 'do not export',
        },
        'android_main_process_pss': {
          'scope': 'android_main_process_pss_sampling',
          'nominal_interval_ms': 2000,
          'sample_count': 2,
          'attempt_count': 3,
          'sampled_peak_bytes': 8192,
          'last_sample_bytes': 4096,
          'pid': 456,
        },
        'android_touch_arrival': {
          'scope': 'android_finger_down_to_activity_dispatch_not_present',
          'sample_count': 4,
          'invalid_clock_samples': 0,
          'omitted_after_sample_cap': 0,
          'latency_ms': {'p50': 2, 'p95': 3, 'p99': 4, 'max': 5},
          'x': 60.0,
          'y': 90.0,
        },
        'display_presented_fps': 60,
      };

  Future<Map<String, Object?>> report(Map<String, Object?> payload) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => payload);
    return const PinePreviewNativeDiagnostics(channel: channel)
        .finish(Future.value('session'));
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'scoped aggregates redact identifiers and never imply presentation',
    () async {
      final decoded = await report(scientificReport());
      final pss = decoded['android_main_process_pss'] as Map;
      expect(decoded['android_main_process_cpu'], {
        'scope': 'android_main_process_cpu_time_not_utilization',
        'status': 'sampled_endpoints',
        'duration_ms': 125,
      });
      final touch = decoded['android_touch_arrival'] as Map;
      final thermal = decoded['thermal'] as Map;
      expect(pss['sampled_peak_bytes'], 8192);
      expect(pss['status'], 'partial');
      expect(pss.containsKey('pid'), isFalse);
      expect(touch['status'], 'sampled');
      expect(touch['latency_ms'], {
        'p50': 2,
        'p95': null,
        'p99': null,
        'max': 5,
      });
      expect(touch.containsKey('x'), isFalse);
      expect(touch.containsKey('y'), isFalse);
      expect(thermal['periodic_peak_status_code'], 3);
      expect(thermal.containsKey('timestamp'), isFalse);
      expect(decoded.containsKey('display_presented_fps'), isFalse);
    },
  );

  test(
    'impossible counters, invalid clocks and older reports fail closed',
    () async {
      final input = scientificReport();
      (input['thermal'] as Map)['periodic_status_sample_count'] = 2;
      (input['android_main_process_cpu'] as Map)['duration_ms'] = -2;
      (input['android_main_process_pss'] as Map)['attempt_count'] = 1;
      (input['android_touch_arrival'] as Map)['invalid_clock_samples'] = 1;
      var decoded = await report(input);
      expect((decoded['android_main_process_cpu'] as Map)['status'],
          'unavailable');
      expect(
        (decoded['android_main_process_pss'] as Map)['status'],
        'unavailable',
      );
      expect((decoded['android_touch_arrival'] as Map)['status'], 'partial');
      expect((decoded['android_touch_arrival'] as Map)['latency_ms'], {
        'p50': null,
        'p95': null,
        'p99': null,
        'max': null,
      });
      expect(
        (decoded['thermal'] as Map).containsKey('periodic_status_counts'),
        isFalse,
      );

      input.remove('android_main_process_pss');
      input.remove('android_touch_arrival');
      decoded = await report(input);
      expect(
        (decoded['android_main_process_pss'] as Map)['status'],
        'unavailable',
      );
      expect(
        (decoded['android_touch_arrival'] as Map)['status'],
        'unavailable',
      );
    },
  );
}
