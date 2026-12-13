import 'dart:collection';
import 'dart:convert';

import 'preview34_full_replay_ipc.dart';

enum PreviewReplayDiagnosticHost { android, linux, unavailable }

enum PreviewReplayDiagnosticOperation {
  launch,
  sessionOpen,
  restart,
  release,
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
  bool _publishedDiskRestore = false;
  bool _cancelAcknowledged = false;
  bool _operationCancelled = false;
  bool _workerCloseAcknowledged = false;
  int? _historicalWorkerPssKib;

  // These fixed facts survive eviction from the rolling event window. They
  // belong to this pane lifetime only and do not identify a worker or request.
  void notePublishedDiskRestore() => _publishedDiskRestore = true;
  void noteWorkerCloseAcknowledged() => _workerCloseAcknowledged = true;

  /// Keep the last confirmed explicit release sample as historical evidence.
  /// This is the last manual PSS of that worker, not freed memory or a
  /// measurement of its replacement. Never retain unsupported host values.
  void noteExplicitWorkerRelease({int? lastManualPssKib}) {
    noteWorkerCloseAcknowledged();
    _historicalWorkerPssKib = _androidPss(lastManualPssKib);
  }

  int? _androidPss(int? value) =>
      host == PreviewReplayDiagnosticHost.android &&
              value != null &&
              value > 0 &&
              value <= maxWorkerPssKib
          ? value
          : null;

  void add(
    PreviewReplayDiagnosticOperation operation,
    PreviewReplayDiagnosticOutcome outcome, {
    PreviewReplayStage? stage,
    int? elapsedMs,
    bool restoredFromDisk = false,
  }) {
    if (operation == PreviewReplayDiagnosticOperation.cancel &&
        outcome == PreviewReplayDiagnosticOutcome.acknowledged) {
      _cancelAcknowledged = true;
    }
    if ((operation == PreviewReplayDiagnosticOperation.prepare ||
            operation == PreviewReplayDiagnosticOperation.audit ||
            operation == PreviewReplayDiagnosticOperation.seek ||
            operation == PreviewReplayDiagnosticOperation.resume) &&
        outcome == PreviewReplayDiagnosticOutcome.cancelled &&
        stage == PreviewReplayStage.cancelled) {
      _operationCancelled = true;
    }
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
      restoredFromDisk:
          restoredFromDisk &&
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
    'worker_pss_kib': _androidPss(workerPssKib),
    if (_historicalWorkerPssKib != null)
      'last_manual_pss_before_confirmed_release_kib': _historicalWorkerPssKib,
    if (_publishedDiskRestore ||
        _cancelAcknowledged ||
        _operationCancelled ||
        _workerCloseAcknowledged)
      'observed': {
        if (_publishedDiskRestore) 'authenticated_disk_restore': true,
        if (_cancelAcknowledged) 'cancel_acknowledged': true,
        if (_operationCancelled) 'operation_cancelled': true,
        if (_workerCloseAcknowledged) 'worker_close_acknowledged': true,
      },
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
