import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_replay_diagnostic.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_full_replay_ipc.dart';

void main() {
  test('retains bounded idle and in-flight close timings independently', () {
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android)
      ..noteWorkerPssAttempt(
        const PreviewReplayPssSample(PreviewReplayPssStatus.timeout),
        elapsedMs: 1500,
      )
      ..noteWorkerPssAttempt(
        PreviewReplayPssSample.decode({'status': 'memoryInfo', 'kib': 732}),
        elapsedMs: 180,
      )
      ..noteExplicitWorkerRelease(lastManualPssKib: 732, elapsedMs: 12)
      ..noteExplicitWorkerRelease(
        elapsedMs: 83,
        interruptedActiveOperation: true,
      )
      ..noteExplicitWorkerRelease(elapsedMs: 600001);
    for (var i = 0; i < PreviewReplayDiagnostic.maxEvents; i++) {
      trace.add(
        PreviewReplayDiagnosticOperation.bookmarkSave,
        PreviewReplayDiagnosticOutcome.acknowledged,
      );
    }
    final report = jsonDecode(trace.toJson()) as Map;
    expect(report['truncated'], isTrue);
    expect(report['worker_lifecycle'], {
      'last_confirmed_idle_close_ms': 12,
      'last_confirmed_close_during_request_ms': 83,
      'manual_pss_sample_observed': true,
      'last_manual_pss_status': 'memoryInfo',
    });
    expect(report['worker_pss_kib'], isNull);
    expect((report['observed'] as Map)['operation_cancelled'], isNull);
  });

  test(
    'strict Preview worker PSS accepts only measured KiB and closed statuses',
    () {
      for (final status in ['debugPss', 'memoryInfo']) {
        final result = PreviewReplayPssSample.decode({
          'status': status,
          'kib': 512,
        });
        expect(result.status.name, status);
        expect(result.kib, 512);
      }
      for (final status in [
        'timeout',
        'rateLimited',
        'unavailable',
        'retired',
      ]) {
        final result = PreviewReplayPssSample.decode({'status': status});
        expect(result.status.name, status);
        expect(result.kib, isNull);
      }
      for (final payload in <Object?>[
        null,
        512,
        {'status': '/private/state'},
        {'status': 'debugPss'},
        {'status': 'memoryInfo', 'kib': 0},
        {'status': 'debugPss', 'kib': 512.0},
        {'status': 'memoryInfo', 'kib': PreviewReplayPssSample.maxKib + 1},
        {'status': 'debugPss', 'kib': 512, 'pid': 1023},
        {'status': 'unavailable', 'kib': 512},
      ]) {
        final result = PreviewReplayPssSample.decode(payload);
        expect(result.status, PreviewReplayPssStatus.invalidResult);
        expect(result.kib, isNull);
      }
    },
  );

  test(
      'failed measurement reports reason without inventing PSS or exporting it on Linux',
      () {
    for (final host in PreviewReplayDiagnosticHost.values) {
      final trace = PreviewReplayDiagnostic(host)
        ..noteWorkerPssAttempt(
          const PreviewReplayPssSample(PreviewReplayPssStatus.rateLimited),
          elapsedMs: 3,
        );
      final report = jsonDecode(trace.toJson()) as Map;
      final android = host == PreviewReplayDiagnosticHost.android;
      expect(
        report['worker_lifecycle'],
        android ? {'last_manual_pss_status': 'rateLimited'} : null,
      );
      expect(report['worker_pss_kib'], isNull);
      expect(report['events'], hasLength(android ? 1 : 0));
    }
  });
}
