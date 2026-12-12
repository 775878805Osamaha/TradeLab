import 'dart:collection';
import 'dart:convert';

import 'preview34_full_replay_ipc.dart';

enum PreviewReplayDiagnosticHost { android, linux, unavailable }

enum PreviewReplayDiagnosticOperation {
  launch,
  sessionOpen,
  restart,
  prepare,
  audit,
  seek,
  resume,
  bookmarkSave,
  cancel,
  workerConnection,
}

enum PreviewReplayDiagnosticOutcome {
  started,
  acknowledged,
  failed,
  cancelled,
  resultSuppressed,
  bookmarkRejected,
  disconnected,
}

typedef _TraceEvent = ({
  PreviewReplayDiagnosticOperation operation,
  PreviewReplayDiagnosticOutcome outcome,
  PreviewReplayStage? stage,
  int? elapsedMs,
  bool restoredFromDisk,
});

/// In-memory and limited to the fixed synthetic route. Its API deliberately
/// accepts no exception text, path, worker/session identity, replay data,
/// clock time, diagnostic payload, or private chart context.
final class PreviewReplayDiagnostic {
  PreviewReplayDiagnostic(this.host);

  static const maxEvents = 24;
  static const maxElapsedMs = 600000;
  static const maxWorkerPssKib = 16 * 1024 * 1024;
  final PreviewReplayDiagnosticHost host;
  final _events = Queue<_TraceEvent>();
  bool _truncated = false;

  void add(
    PreviewReplayDiagnosticOperation operation,
    PreviewReplayDiagnosticOutcome outcome, {
    PreviewReplayStage? stage,
    int? elapsedMs,
    bool restoredFromDisk = false,
  }) {
    final timingAllowed = switch (outcome) {
      PreviewReplayDiagnosticOutcome.acknowledged ||
      PreviewReplayDiagnosticOutcome.failed ||
      PreviewReplayDiagnosticOutcome.cancelled ||
      PreviewReplayDiagnosticOutcome.resultSuppressed =>
        elapsedMs != null && elapsedMs >= 0 && elapsedMs <= maxElapsedMs,
      _ => false,
    };
    if (_events.length == maxEvents) {
      _events.removeFirst();
      _truncated = true;
    }
    _events.addLast((
      operation: operation,
      outcome: outcome,
      stage: stage,
      elapsedMs: timingAllowed ? elapsedMs : null,
      restoredFromDisk: restoredFromDisk &&
          outcome == PreviewReplayDiagnosticOutcome.acknowledged &&
          (operation == PreviewReplayDiagnosticOperation.seek ||
              operation == PreviewReplayDiagnosticOperation.resume),
    ));
  }

  String toJson({int? workerPssKib}) => jsonEncode({
    'schema': 'tradelab.preview34.synthetic-replay-diagnostic.v1',
    'host': host.name,
    'dataset': 'fixedSynthetic',
    'truncated': _truncated,
    'worker_pss_kib':
        host == PreviewReplayDiagnosticHost.android &&
            workerPssKib != null &&
            workerPssKib > 0 &&
            workerPssKib <= maxWorkerPssKib
        ? workerPssKib
        : null,
    'events': [
      for (final event in _events)
        {
          'operation': event.operation.name,
          'outcome': event.outcome.name,
          if (event.stage != null) 'stage': event.stage!.name,
          if (event.elapsedMs != null) 'elapsed_ms': event.elapsedMs,
          if (event.restoredFromDisk) 'authenticated_disk_restore': true,
        },
    ],
  });
}
