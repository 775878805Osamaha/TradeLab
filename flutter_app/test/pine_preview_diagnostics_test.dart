import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_preview_diagnostics.dart';

FrameTiming frame(int wallUs, int build, int raster) => FrameTiming(
  vsyncStart: 1000,
  buildStart: 1100,
  buildFinish: 1100 + build,
  rasterStart: 1200 + build,
  rasterFinish: 1200 + build + raster,
  rasterFinishWallTime: wallUs,
);

void main() {
  test(
    'capture boundaries filter delayed batches and count aligned overruns',
    () {
      final sample = PinePreviewFrameSamples(startEpochUs: 100);
      sample.add([frame(90, 100000, 0), frame(100, 17000, 20000)]);
      sample.stopEpochUs = 300;
      sample.add([frame(300, 200, 100), frame(301, 100000, 0)]);
      final report = sample.report(durationUs: 1000000, stableWallClock: true);
      expect(report['frame_count'], 2);
      expect(report['window_engine_fps'], 2.0);
      expect(report['build_us'], {
        'p50': 200,
        'p95': 17000,
        'p99': 17000,
        'max': 17000,
      });
      final slow = report['slow_frames']! as Map<String, Map<String, int>>;
      expect(slow['60hz'], {
        'build_over': 1,
        'raster_over': 1,
        'either_stage_over': 1,
        'total_span_over': 1,
      });
    },
  );

  test('empty, truncated and clock-unstable sessions expose no FPS', () {
    final sample = PinePreviewFrameSamples(startEpochUs: 100, maxFrames: 1);
    final empty = sample.report(durationUs: 1000000, stableWallClock: true);
    expect(empty['status'], 'no_engine_timings_received');
    expect(empty['window_engine_fps'], isNull);
    sample.add([frame(100, 1000, 1000), frame(101, 1000, 1000)]);
    final capped = sample.report(durationUs: 1000000, stableWallClock: true);
    expect(capped['status'], 'sample_limit_reached');
    expect(capped['window_engine_fps'], isNull);
    final unstable = sample.report(durationUs: 1000000, stableWallClock: false);
    expect(unstable['status'], 'unstable_clock');
    expect(unstable['window_engine_fps'], isNull);
  });

  testWidgets(
    'does not sample before opt-in; exports explicit missing metrics',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PinePreviewDiagnosticsPanel())),
      );
      expect(find.text('Copy diagnostic JSON'), findsNothing);
      await tester.tap(find.text('Record frames'));
      await tester.pump();
      await tester.tap(find.text('Stop recording'));
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('Copy diagnostic JSON'));
      await tester.pump();
      final report = jsonDecode(copied!) as Map<String, dynamic>;
      expect(report['schema'], 'tradelab.preview.diagnostics.v1');
      expect(report['flutter_mode'], 'debug');
      expect(report['stop_reason'], 'user');
      expect(
        report['unavailable'],
        containsAll(['touch_to_present_us', 'display_presented_fps']),
      );
      expect(report['memory']['worker_rss_bytes'], isNull);
      expect(report['presentation'], {
        'display_presented_fps': null,
        'dropped_frames': null,
        'touch_to_present_us': null,
      });
      expect(
        report.keys,
        unorderedEquals([
          'schema',
          'os',
          'flutter_mode',
          'stop_reason',
          'window_us',
          'engine_frames',
          'memory',
          'presentation',
          'unavailable',
        ]),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
