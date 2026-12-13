import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_replay_diagnostic.dart';

void main() {
  test('retains bounded idle and in-flight close timings independently', () {
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android)
      ..noteWorkerPssAttempt(null, elapsedMs: 1500)
      ..noteWorkerPssAttempt(732, elapsedMs: 180)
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
    });
    expect(report['worker_pss_kib'], isNull);
    expect((report['observed'] as Map)['operation_cancelled'], isNull);
  });
}
