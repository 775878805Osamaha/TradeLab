import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pine_runtime/pine_workspace_chart.dart';
import 'preview34_full_replay_ipc.dart';
import 'preview34_replay_diagnostic.dart';
import 'preview34_replay_transport.dart';
import 'preview34_ui.dart';

/// Explicit synthetic mode of the same chart tab; the market/Pine workspace
/// does not enter this route and the application's normal Replay limits stand.
final class PreviewFullReplayPane extends StatefulWidget {
  const PreviewFullReplayPane({super.key, required this.onExit});
  final VoidCallback onExit;

  @override
  State<PreviewFullReplayPane> createState() => _PreviewFullReplayPaneState();
}

final class _PreviewFullReplayPaneState extends State<PreviewFullReplayPane>
    with WidgetsBindingObserver {
  final _diagnostic = PreviewReplayDiagnostic(
    Platform.isAndroid
        ? PreviewReplayDiagnosticHost.android
        : Platform.isLinux
            ? PreviewReplayDiagnosticHost.linux
            : PreviewReplayDiagnosticHost.unavailable,
  );
  PreviewFullReplayClient? _client;
  PreviewFullReplayFrame? _frame;
  int? _request;
  int _saved = 0, _generation = 0, _cursor = 0;
  bool _busy = false, _failed = false, _cancelled = false, _verified = false;
  bool _lost = false, _saveFailed = false;
  PreviewReplayStage? _failureStage;
  bool _pssPending = false, _pssRequested = false;
  int? _workerPssKib;
  bool? _diagnosticCopied;
  bool _copyPending = false;
  bool _showWorkerTools = false;
  Timer? _nextPlaybackBar;
  bool _playing = false;
  bool _foreground = true, _backgroundPaused = false;
  bool _playbackRead = false, _abandonPlaybackRead = false;
  int _speed = 1;
  bool get _workUnavailable => _busy || _pssPending;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    binding.addObserver(this);
    unawaited(_run(_connect));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    setState(() => _foreground = foreground);
    if (!foreground && _playing) _interruptPlayback(background: true);
  }

  bool _current(int generation) => mounted && generation == _generation;

  Future<void> _connect(int generation) async {
    final client = await _observe(
      generation,
      PreviewReplayDiagnosticOperation.launch,
      PreviewFullReplayClient.launch,
      fallback: PreviewReplayStage.availability,
    );
    if (!_current(generation)) {
      await client.dispose();
      return;
    }
    try {
      await _observe(
        generation,
        PreviewReplayDiagnosticOperation.sessionOpen,
        client.open,
        fallback: PreviewReplayStage.sessionOpen,
      );
      if (!_current(generation)) {
        await client.dispose();
        return;
      }
      if (client.isClosed) {
        _diagnostic.add(
          PreviewReplayDiagnosticOperation.workerConnection,
          PreviewReplayDiagnosticOutcome.disconnected,
          stage: client.failureStage ?? PreviewReplayStage.workerTransport,
        );
        throw const PreviewReplayFailure(PreviewReplayStage.workerTransport);
      }
      _client = client;
      if (client.rejectedBookmark) {
        _diagnostic.add(
          PreviewReplayDiagnosticOperation.sessionOpen,
          PreviewReplayDiagnosticOutcome.bookmarkRejected,
        );
      }
      unawaited(client.closed.then((_) {
        if (!mounted || !identical(_client, client)) return;
        setState(() {
          _generation++;
          _clearConnection();
          _lost = true;
          _failureStage =
              client.failureStage ?? PreviewReplayStage.workerTransport;
          _diagnostic.add(
            PreviewReplayDiagnosticOperation.workerConnection,
            PreviewReplayDiagnosticOutcome.disconnected,
            stage: _failureStage,
          );
        });
        unawaited(client.dispose());
      }));
    } on Object {
      await client.dispose();
      rethrow;
    }
  }

  Future<T> _observe<T>(
    int generation,
    PreviewReplayDiagnosticOperation operation,
    Future<T> Function() effect, {
    PreviewReplayStage? fallback,
  }) async {
    _diagnostic.add(operation, PreviewReplayDiagnosticOutcome.started);
    final elapsed = Stopwatch()..start();
    try {
      final result = await effect();
      if (_current(generation)) {
        final suppressed = (_cancelled || _abandonPlaybackRead) &&
            operation != PreviewReplayDiagnosticOperation.cancel;
        _diagnostic.add(
          operation,
          suppressed
              ? PreviewReplayDiagnosticOutcome.resultSuppressed
              : PreviewReplayDiagnosticOutcome.acknowledged,
          elapsedMs: elapsed.elapsedMilliseconds,
          restoredFromDisk:
              result is PreviewFullReplayFrame && result.restoredFromDisk,
        );
      }
      return result;
    } on Object catch (error) {
      if (_current(generation)) {
        final stage = error is PreviewReplayFailure ? error.stage : fallback;
        _diagnostic.add(
          operation,
          stage == PreviewReplayStage.cancelled
              ? PreviewReplayDiagnosticOutcome.cancelled
              : PreviewReplayDiagnosticOutcome.failed,
          stage: stage,
          elapsedMs: elapsed.elapsedMilliseconds,
        );
      }
      if (error is! PreviewReplayFailure && fallback != null) {
        throw PreviewReplayFailure(fallback);
      }
      rethrow;
    }
  }

  Future<void> _run(Future<void> Function(int) operation,
      {bool continuePlayback = false}) async {
    if (_busy || _pssPending) return;
    final id = ++_generation;
    setState(() {
      if (!continuePlayback) {
        _pausePlayback();
        _backgroundPaused = false;
      }
      _playbackRead = continuePlayback;
      _abandonPlaybackRead = false;
      _busy = true;
      _failed = false;
      _cancelled = false;
      _lost = false;
      _saveFailed = false;
      _failureStage = null;
      _diagnosticCopied = null;
    });
    try {
      await operation(id);
    } on Object catch (error) {
      if (_current(id) && !_cancelled && !_abandonPlaybackRead) {
        setState(() {
          _failed = true;
          _failureStage = error is PreviewReplayFailure
              ? error.stage
              : PreviewReplayStage.otherOperation;
        });
      }
    } finally {
      if (_current(id)) {
        setState(() {
          _busy = false;
          _request = null;
          _playbackRead = _abandonPlaybackRead = false;
        });
      }
    }
  }

  Future<void> _prepare(int generation) async {
    final client = _client!;
    _verified = false;
    final saved = await _observe(
      generation,
      PreviewReplayDiagnosticOperation.prepare,
      () {
        final job = client.prepare((saved) {
          if (_current(generation) && !_cancelled) {
            setState(() => _saved = saved);
          }
        });
        setState(() => _request = job.$1);
        return job.$2;
      },
      fallback: PreviewReplayStage.indexPrepare,
    );
    if (!_current(generation) || _cancelled) return;
    setState(() {
      _saved = saved;
      _request = null;
    });
    await _observe(
      generation,
      PreviewReplayDiagnosticOperation.audit,
      () {
        final job = client.audit();
        setState(() => _request = job.$1);
        return job.$2;
      },
      fallback: PreviewReplayStage.indexAudit,
    );
    if (_current(generation) && !_cancelled) setState(() => _verified = true);
  }

  void _clearConnection() {
    _pausePlayback();
    _backgroundPaused = _playbackRead = _abandonPlaybackRead = false;
    _client = null;
    _frame = null;
    _request = null;
    _saved = 0;
    _cursor = 0;
    _verified = false;
    _busy = false;
    _pssPending = false;
    _pssRequested = false;
    _workerPssKib = null;
  }

  Future<void> _restart(int generation) async {
    final old = _client;
    setState(() {
      _clearConnection();
      _busy = true;
    });
    await _observe(
      generation,
      PreviewReplayDiagnosticOperation.restart,
      () async {
        await old?.dispose();
        if (_current(generation)) {
          if (old?.transportCloseAcknowledged == true) {
            _diagnostic.noteWorkerCloseAcknowledged();
          }
          await _connect(generation);
        }
      },
      fallback: PreviewReplayStage.workerTransport,
    );
  }

  Future<void> _release(
    int generation, {
    bool interruptedActiveOperation = false,
  }) async {
    final old = _client!;
    final lastManualPssKib = _workerPssKib;
    // Keep the pane and report open for inspection, but suppress every frame
    // from this client before waiting on transport retirement.
    setState(() {
      _clearConnection();
      _busy = true;
    });
    await _observe(
      generation,
      PreviewReplayDiagnosticOperation.release,
      () async {
        final elapsed = Stopwatch()..start();
        await old.dispose();
        if (!old.transportCloseAcknowledged) {
          throw const PreviewReplayFailure(PreviewReplayStage.workerTransport);
        }
        if (_current(generation)) {
          _diagnostic.noteExplicitWorkerRelease(
            lastManualPssKib: lastManualPssKib,
            elapsedMs: elapsed.elapsedMilliseconds,
            interruptedActiveOperation: interruptedActiveOperation,
          );
        }
      },
      fallback: PreviewReplayStage.workerTransport,
    );
  }

  Future<void> _stopActiveWorker() async {
    if (!_busy || _request == null || _client == null) return;
    // Retire the request generation before closing the transport. A delayed
    // success/ack from this worker cannot render bars or reopen its controls.
    final generation = ++_generation;
    setState(() {
      _cancelled = false;
      _failed = false;
      _failureStage = null;
      _diagnosticCopied = null;
    });
    try {
      await _release(generation, interruptedActiveOperation: true);
    } on Object catch (error) {
      if (_current(generation)) {
        setState(() {
          _failed = true;
          _failureStage = error is PreviewReplayFailure
              ? error.stage
              : PreviewReplayStage.workerTransport;
        });
      }
    } finally {
      if (_current(generation)) setState(() => _busy = false);
    }
  }

  static const _maxCursor = 11481;

  void _selectCursor(int target) {
    if (_busy || _client == null) return;
    final clamped = target.clamp(0, _maxCursor).toInt();
    if (clamped == _cursor) return;
    setState(() {
      _pausePlayback();
      _cursor = clamped;
      if (_frame?.cursor != clamped) _frame = null;
    });
  }

  Future<void> _seek(int generation) => _seekTo(generation, _cursor);

  void _pausePlayback() {
    _playing = false;
    _nextPlaybackBar?.cancel();
    _nextPlaybackBar = null;
  }

  void _interruptPlayback({bool background = false}) {
    final active = _playbackRead && _request != null;
    final request = _request;
    final client = _client;
    final generation = _generation;
    setState(() {
      _pausePlayback();
      _backgroundPaused = background;
      if (active) {
        // The displayed, verified frame owns the cursor. An offscreen
        // autoplay reply is never shown and cannot become the next origin.
        _abandonPlaybackRead = true;
      }
    });
    if (active && client != null && request != null) {
      unawaited(_observe(
        generation,
        PreviewReplayDiagnosticOperation.cancel,
        () => client.cancel(request),
      ).onError((error, stackTrace) {
        // The seek may have already finished at the worker. The frame
        // publication fence remains authoritative even if cancellation races.
      }));
    }
  }

  void _schedulePlayback() {
    _nextPlaybackBar?.cancel();
    if (!_foreground) return;
    _nextPlaybackBar = Timer(Duration(milliseconds: 1000 ~/ _speed), () async {
      _nextPlaybackBar = null;
      if (!mounted ||
          !_foreground ||
          !_playing ||
          _client == null ||
          _workUnavailable) return;
      final target = _cursor + 1;
      if (target > _maxCursor) {
        setState(_pausePlayback);
        return;
      }
      // Await the single IPC result before scheduling again. Playback never
      // queues stale seeks and never persists a bookmark for every candle.
      await _run(
        (generation) => _seekTo(generation, target, remember: false),
        continuePlayback: true,
      );
      if (!mounted || !_playing) return;
      if (_failed ||
          _cancelled ||
          _frame?.cursor != target ||
          target == _maxCursor) {
        setState(_pausePlayback);
        return;
      }
      _schedulePlayback();
    });
  }

  void _togglePlayback() {
    if (!_foreground) return;
    if (_playing) {
      _interruptPlayback();
    } else if (_frame != null && !_workUnavailable && _cursor < _maxCursor) {
      setState(() {
        _playing = true;
        _backgroundPaused = false;
      });
      _schedulePlayback();
    }
  }

  Future<void> _changeSpeed() async {
    final owner = _client;
    final generation = _generation;
    final selected = await showPreviewReplaySpeed(context, _speed);
    if (!_current(generation) ||
        !identical(_client, owner) ||
        selected == null ||
        selected == _speed) {
      return;
    }
    setState(() => _speed = selected);
    if (_playing && !_workUnavailable) _schedulePlayback();
  }

  void _step(int distance) {
    final target = _cursor + distance;
    if (_workUnavailable || target < 0 || target > _maxCursor) return;
    setState(_pausePlayback);
    unawaited(_run((generation) => _seekTo(generation, target)));
  }

  Future<void> _seekTo(
    int generation,
    int target, {
    bool resume = false,
    bool remember = true,
  }) async {
    final client = _client!;
    // A forward request may keep the already verified prefix visible. A
    // rewind must remove the later prefix before sending any request.
    setState(() {
      // A pending autoplay seek has no new displayed cursor yet.
      if (!_playbackRead) _cursor = target;
      if ((_frame?.cursor ?? 0) > target) _frame = null;
    });
    final frame = await _observe(
      generation,
      resume
          ? PreviewReplayDiagnosticOperation.resume
          : PreviewReplayDiagnosticOperation.seek,
      () {
        final job = client.seek(target);
        setState(() => _request = job.$1);
        return job.$2;
      },
      fallback: PreviewReplayStage.seek,
    );
    if (!_current(generation) || _cancelled || _abandonPlaybackRead) return;
    setState(() {
      _request = null;
      _cursor = frame.cursor;
      _frame = frame;
    });
    if (frame.restoredFromDisk) _diagnostic.notePublishedDiskRestore();
    if (remember && client.canBookmark) {
      try {
        await _observe(
          generation,
          PreviewReplayDiagnosticOperation.bookmarkSave,
          () => client.remember(frame.cursor),
          fallback: PreviewReplayStage.otherOperation,
        );
      } on Object {
        if (_current(generation)) setState(() => _saveFailed = true);
      }
    }
  }

  Future<void> _sampleWorkerPss() async {
    final client = _client;
    if (client == null || !client.canSampleWorkerPss || _busy || _pssPending) {
      return;
    }
    setState(() {
      _pausePlayback();
      _pssRequested = true;
      _pssPending = true;
      _workerPssKib = null;
    });
    final elapsed = Stopwatch()..start();
    final sample = await client.sampleWorkerPss();
    if (!mounted || !identical(_client, client) || client.isClosed) return;
    setState(() {
      _pssPending = false;
      _workerPssKib = sample.kib;
      _diagnostic.noteWorkerPssAttempt(
        sample,
        elapsedMs: elapsed.elapsedMilliseconds,
      );
    });
  }

  Future<void> _cancel() async {
    final request = _request;
    final client = _client;
    if (request == null || client == null || _cancelled) return;
    final generation = _generation;
    setState(() {
      _pausePlayback();
      _cancelled = true;
    });
    try {
      await _observe(
        generation,
        PreviewReplayDiagnosticOperation.cancel,
        () => client.cancel(request),
        fallback: PreviewReplayStage.otherOperation,
      );
    } on Object {
      // The normal operation may already have completed. Its stale result
      // was suppressed as soon as Cancel was requested.
    }
  }

  Future<void> _copyDiagnostic() async {
    if (_copyPending) return;
    final snapshot = _diagnostic.toJson(workerPssKib: _workerPssKib);
    setState(() => _copyPending = true);
    var copied = false;
    try {
      // Explicit user gesture only. No file, network upload or automatic copy.
      await Clipboard.setData(ClipboardData(text: snapshot));
      copied = true;
    } on Object {
      // The OS clipboard may be unavailable. Never forward raw error text.
    } finally {
      if (mounted) {
        setState(() {
          _copyPending = false;
          _diagnosticCopied = copied;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pausePlayback();
    _generation++;
    final client = _client;
    if (client != null) unawaited(client.dispose());
    super.dispose();
  }

  Widget _copyDiagnosticAction(String Function(String, String) l) =>
      PreviewAction(
        key: const Key('preview34-full-context-copy-diagnostic'),
        label: l('نسخ تقرير Replay JSON', 'Copy Replay JSON report'),
        showLabel: true,
        onPressed: _copyPending ? null : () => unawaited(_copyDiagnostic()),
      );

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final frame = _frame;
    final plot = frame?.plot;
    final bookmark = _client?.bookmarkedCursor;
    final palette = PreviewPalette.of(context);
    final connectionNotice = _failed ||
        _lost ||
        _saveFailed ||
        _cancelled ||
        _client?.rejectedBookmark == true;
    return Column(
      key: const Key('preview34-full-context-pane'),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l('Replay تجريبي · اصطناعي', 'Replay preview · Synthetic'),
                  key: const Key('preview34-full-context-mode'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_client != null)
                PreviewAction(
                  key: const Key('preview34-full-context-worker-tools'),
                  label: _showWorkerTools
                      ? l('إخفاء أدوات العامل', 'Hide worker tools')
                      : l('أدوات العامل', 'Worker tools'),
                  icon: Icons.more_horiz,
                  flatSelection: true,
                  selected: _showWorkerTools,
                  onPressed: () =>
                      setState(() => _showWorkerTools = !_showWorkerTools),
                ),
              PreviewAction(
                key: const Key('preview34-full-context-exit'),
                label: l('خروج من Replay', 'Exit Replay'),
                icon: Icons.close,
                onPressed: widget.onExit,
              ),
            ],
          ),
        ),
        if (_backgroundPaused)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 5, 12, 5),
            child: Text(
              _foreground
                  ? l('اضغط تشغيل للمتابعة من آخر شمعة مؤكدة.',
                      'Press Play to continue from the last verified bar.')
                  : l('توقّف Replay في الخلفية.',
                      'Replay paused in the background.'),
              key: const Key('preview34-full-context-background-pause'),
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
          ),
        if (_busy)
          Semantics(
            label: l('Replay قيد التنفيذ', 'Replay operation in progress'),
            child: ColoredBox(
              color: palette.line,
              child: SizedBox(
                height: 2,
                width: double.infinity,
                child: FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: _saved > 0 && _saved < 638 ? _saved / 638 : 1,
                  child: ColoredBox(color: palette.accent),
                ),
              ),
            ),
          ),
        Expanded(
          child: frame == null || frame.candles.isEmpty
              ? Center(
                  child: Text(
                    l(
                      'اختر موضعًا لعرض الشموع المكشوفة فقط',
                      'Choose a position to see revealed candles only',
                    ),
                  ),
                )
              : PineWorkspaceChart(
                  key: const Key('preview34-full-context-verified-chart'),
                  lanes: const [],
                  historicalCandles: frame.candles,
                  fillAvailableSpace: true,
                  navigationWitness: true,
                  fullWitnessLabel: l('اصطناعي · دقيقة', 'Synthetic · 1 min'),
                ),
        ),
        if (_showWorkerTools && plot != null)
          Text(l('المؤشر الاصطناعي: $plot', 'Synthetic indicator: $plot')),
        if (_showWorkerTools && frame != null && frame.rejectedAnchors > 0)
          Text(
            l(
              'تم تجاوز نقطة فهرس غير سليمة',
              'An invalid index anchor was skipped',
            ),
          ),
        if (_showWorkerTools && _client != null)
          Text(
            _verified
                ? l('فهرس موثّق: 638 / 638', 'Verified index: 638 / 638')
                : l(
                    'نقاط محفوظة: $_saved / 638',
                    'Saved anchors: $_saved / 638',
                  ),
          ),
        if (_failed)
          Text(
            l(
              'تعذّرت العملية دون نشر بيانات غير موثّقة',
              'Operation failed without publishing unverified data',
            ),
          ),
        if ((_failed || _lost) && _failureStage != null)
          Text(
            '${l('مرحلة التشخيص', 'Diagnostic stage')}: ${_failureStage!.name}',
            key: const Key('preview34-full-context-diagnostic-stage'),
          ),
        if (connectionNotice) _copyDiagnosticAction(l),
        if (_diagnosticCopied case final copied?)
          Semantics(
            liveRegion: true,
            child: Text(
              copied
                  ? l('تم نسخ تقرير Replay', 'Replay report copied')
                  : l('تعذّر نسخ التقرير', 'Could not copy the report'),
            ),
          ),
        if (_cancelled)
          Text(
            l(
              'طُلب الإلغاء. لن تُعرض نتيجة هذا الطلب.',
              'Cancel requested. This result will not be shown.',
            ),
          ),
        if (_lost)
          Text(
            l(
              'توقف العامل. أعد الاتصال لاستعادة موضع موثّق.',
              'Worker stopped. Reconnect to restore a verified position.',
            ),
          ),
        if (_client?.rejectedBookmark == true)
          Text(
            l(
              'تعذّر التحقق من موضع الجلسة السابق.',
              'The previous position did not pass verification.',
            ),
          ),
        if (_saveFailed)
          Text(
            l(
              'الموضع صالح للعرض، لكن تعذر حفظه.',
              'Position is valid but was not saved.',
            ),
          ),
        if (_showWorkerTools && _client?.canSampleWorkerPss == true)
          PreviewAction(
            key: const Key('preview34-full-context-worker-pss'),
            label: l('قياس PSS للعامل مرة واحدة', 'Sample worker PSS once'),
            showLabel: true,
            onPressed:
                _workUnavailable ? null : () => unawaited(_sampleWorkerPss()),
          ),
        if (_showWorkerTools && _pssRequested)
          Text(
            _pssPending
                ? l('جارٍ قياس العامل…', 'Sampling worker…')
                : _workerPssKib == null
                    ? l('قياس العامل غير متاح', 'Worker sample unavailable')
                    : l(
                        'PSS للعامل: $_workerPssKib KiB (عينة واحدة)',
                        'Worker PSS: $_workerPssKib KiB (one sample)',
                      ),
          ),
        if (_client != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(top: BorderSide(color: palette.line)),
            ),
            child: Column(
              key: const Key('preview34-full-context-transport'),
              children: [
                PreviewReplayTimeline(
                  sliderKey: const Key('preview34-full-context-position'),
                  length: _maxCursor,
                  value: _cursor.toDouble(),
                  onChanged: _workUnavailable
                      ? null
                      : (value) => _selectCursor(value.round()),
                  onChangeEnd:
                      _workUnavailable ? null : (_) => unawaited(_run(_seek)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          frame?.cursor == _cursor
                              ? l('موضع موثّق', 'Verified position')
                              : l('الموضع المحدد', 'Selected position'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ),
                      Text(
                        '$_cursor / $_maxCursor',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(color: palette.ink, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    children: [
                      PreviewAction(
                        key: const Key('preview34-full-context-prev'),
                        label: l('الشمعة السابقة', 'Previous bar'),
                        icon: Icons.skip_previous,
                        onPressed: _workUnavailable || _cursor == 0
                            ? null
                            : () => _step(-1),
                      ),
                      PreviewAction(
                        key: const Key('preview34-full-context-play'),
                        label: _playing
                            ? l('إيقاف مؤقت', 'Pause')
                            : _backgroundPaused
                                ? l('استئناف Replay', 'Resume Replay')
                                : l('تشغيل', 'Play'),
                        icon: _playing ? Icons.pause : Icons.play_arrow,
                        selected: _playing,
                        flatSelection: true,
                        onPressed: _foreground &&
                                (_playing ||
                                    (!_workUnavailable &&
                                        frame != null &&
                                        _cursor < _maxCursor))
                            ? _togglePlayback
                            : null,
                      ),
                      PreviewAction(
                        key: const Key('preview34-full-context-next'),
                        label: l('الشمعة التالية', 'Next bar'),
                        icon: Icons.skip_next,
                        onPressed: _workUnavailable || _cursor == _maxCursor
                            ? null
                            : () => _step(1),
                      ),
                      PreviewAction(
                        key: const Key('preview34-full-context-speed'),
                        label: l(
                            'سرعة Replay: $_speed×', 'Replay speed: $_speed×'),
                        visibleLabel: '$_speed×',
                        showLabel: true,
                        flatSelection: true,
                        onPressed: _changeSpeed,
                      ),
                      const Spacer(),
                      PreviewAction(
                        key: const Key('preview34-full-context-seek'),
                        label: l('انتقال', 'Seek'),
                        icon: Icons.chevron_right,
                        onPressed: _workUnavailable
                            ? null
                            : () => unawaited(_run(_seek)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_request != null)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              PreviewAction(
                key: const Key('preview34-full-context-cancel'),
                label: l('إلغاء العملية', 'Cancel operation'),
                showLabel: true,
                onPressed: _cancelled ? null : () => unawaited(_cancel()),
              ),
              PreviewAction(
                key: const Key('preview34-full-context-stop-active'),
                label: l('إيقاف العامل الآن', 'Stop worker now'),
                showLabel: true,
                onPressed: () => unawaited(_stopActiveWorker()),
              ),
            ],
          ),
        if (bookmark != null && frame == null)
          PreviewAction(
            key: const Key('preview34-full-context-resume'),
            label: l('استئناف من $bookmark', 'Resume at $bookmark'),
            showLabel: true,
            onPressed: _workUnavailable
                ? null
                : () => unawaited(
                      _run(
                        (generation) =>
                            _seekTo(generation, bookmark, resume: true),
                      ),
                    ),
          ),
        if (_showWorkerTools || _client == null)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (_client == null && !_busy)
                  PreviewAction(
                    key: const Key('preview34-full-context-connect'),
                    label: l('اتصال بالعامل', 'Connect worker'),
                    showLabel: true,
                    onPressed: () => unawaited(_run(_connect)),
                  ),
                if (_client != null)
                  PreviewAction(
                    key: const Key('preview34-full-context-prepare'),
                    label: l('بناء أو استئناف الفهرس', 'Build or resume index'),
                    showLabel: true,
                    onPressed: _workUnavailable
                        ? null
                        : () => unawaited(_run(_prepare)),
                  ),
                if (_client?.canBookmark == true)
                  PreviewAction(
                    key: const Key('preview34-full-context-restart'),
                    label: l('إعادة تشغيل العامل', 'Restart worker'),
                    showLabel: true,
                    onPressed: _workUnavailable
                        ? null
                        : () => unawaited(_run(_restart)),
                  ),
                if (_client != null)
                  PreviewAction(
                    key: const Key('preview34-full-context-release'),
                    label: l('إيقاف العامل', 'Release worker'),
                    showLabel: true,
                    onPressed: _workUnavailable
                        ? null
                        : () => unawaited(_run(_release)),
                  ),
                if (!connectionNotice) _copyDiagnosticAction(l),
              ],
            ),
          ),
      ],
    );
  }
}
