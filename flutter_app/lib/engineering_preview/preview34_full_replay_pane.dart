import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace_chart.dart';
import 'preview34_full_replay_ipc.dart';
import 'preview34_ui.dart';

/// Explicit synthetic mode of the same chart tab; the market/Pine workspace
/// does not enter this route and the application's normal Replay limits stand.
final class PreviewFullReplayPane extends StatefulWidget {
  const PreviewFullReplayPane({super.key, required this.onExit});
  final VoidCallback onExit;

  @override
  State<PreviewFullReplayPane> createState() => _PreviewFullReplayPaneState();
}

final class _PreviewFullReplayPaneState extends State<PreviewFullReplayPane> {
  PreviewFullReplayClient? _client;
  PreviewFullReplayFrame? _frame;
  int? _request;
  int _saved = 0, _generation = 0, _cursor = 0;
  bool _busy = false, _failed = false, _cancelled = false, _verified = false;
  bool _lost = false, _saveFailed = false;
  PreviewReplayStage? _failureStage;
  bool _pssPending = false, _pssRequested = false;
  int? _workerPssKib;

  @override
  void initState() {
    super.initState();
    unawaited(_run(_connect));
  }

  bool _current(int generation) => mounted && generation == _generation;

  Future<void> _connect(int generation) async {
    final client = await PreviewFullReplayClient.launch();
    if (!_current(generation)) {
      await client.dispose();
      return;
    }
    try {
      await client.open();
      if (!_current(generation)) {
        await client.dispose();
        return;
      }
      if (client.isClosed) throw StateError('Replay worker exited');
      _client = client;
      unawaited(client.closed.then((_) {
        if (!mounted || !identical(_client, client)) return;
        setState(() {
          _generation++;
          _clearConnection();
          _lost = true;
          _failureStage = client.failureStage;
        });
        unawaited(client.dispose());
      }));
    } on Object {
      await client.dispose();
      rethrow;
    }
  }

  Future<void> _run(Future<void> Function(int) operation) async {
    if (_busy) return;
    final id = ++_generation;
    setState(() {
      _busy = true;
      _failed = false;
      _cancelled = false;
      _lost = false;
      _saveFailed = false;
      _failureStage = null;
    });
    try {
      await operation(id);
    } on Object catch (error) {
      if (_current(id) && !_cancelled) {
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
        });
      }
    }
  }

  Future<void> _prepare(int generation) async {
    final client = _client!;
    _verified = false;
    final job = client.prepare((saved) {
      if (_current(generation) && !_cancelled) setState(() => _saved = saved);
    });
    setState(() => _request = job.$1);
    final saved = await job.$2;
    if (!_current(generation) || _cancelled) return;
    setState(() {
      _saved = saved;
      _request = null;
    });
    await client.verify();
    if (_current(generation) && !_cancelled) setState(() => _verified = true);
  }

  void _clearConnection() {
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
    await old?.dispose();
    if (_current(generation)) await _connect(generation);
  }

  Future<void> _seek(int generation) => _seekTo(generation, _cursor);

  Future<void> _seekTo(int generation, int target) async {
    final client = _client!;
    final job = client.seek(target);
    // A restart or rewind cannot preserve a previous frame on screen.
    setState(() {
      _cursor = target;
      _frame = null;
      _request = job.$1;
    });
    final frame = await job.$2;
    if (!_current(generation) || _cancelled) return;
    setState(() {
      _request = null;
      _frame = frame;
    });
    if (client.canBookmark) {
      try {
        await client.remember(frame.cursor);
      } on Object {
        if (_current(generation)) setState(() => _saveFailed = true);
      }
    }
  }

  Future<void> _sampleWorkerPss() async {
    final client = _client;
    if (client == null || !client.canSampleWorkerPss || _pssPending) return;
    setState(() {
      _pssRequested = true;
      _pssPending = true;
      _workerPssKib = null;
    });
    final value = await client.sampleWorkerPssKib();
    if (!mounted || !identical(_client, client) || client.isClosed) return;
    setState(() {
      _pssPending = false;
      _workerPssKib = value;
    });
  }

  Future<void> _cancel() async {
    final request = _request;
    final client = _client;
    if (request == null || client == null || _cancelled) return;
    setState(() => _cancelled = true);
    try {
      await client.cancel(request);
    } on Object {
      // The normal operation may already have completed. Its stale result
      // was suppressed as soon as Cancel was requested.
    }
  }

  @override
  void dispose() {
    _generation++;
    final client = _client;
    if (client != null) unawaited(client.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final frame = _frame;
    final bookmark = _client?.bookmarkedCursor;
    return Column(
      key: const Key('preview34-full-context-pane'),
      children: [
        PreviewRow(
          title: l('Replay الكامل · بيانات اصطناعية',
              'Full Replay · synthetic data'),
          subtitle: l('لا أسعار سوق أو استراتيجيات خاصة',
              'No market quotes or private strategies'),
          onTap: null,
          trailing: PreviewAction(
            key: const Key('preview34-full-context-exit'),
            label: l('خروج', 'Exit'),
            icon: Icons.close,
            onPressed: widget.onExit,
          ),
        ),
        if (_busy)
          LinearProgressIndicator(
              value: _saved == 0 || _saved == 638 ? null : _saved / 638,
              minHeight: 2),
        Expanded(
          child: frame == null || frame.candles.isEmpty
              ? Center(
                  child: Text(l('اختر موضعًا لعرض الشموع المكشوفة فقط',
                      'Choose a position to see revealed candles only')))
              : PineWorkspaceChart(
                  key: ValueKey(('synthetic', frame.cursor)),
                  lanes: const [],
                  historicalCandles: frame.candles,
                  fillAvailableSpace: true,
                  navigationWitness: true,
                  fullWitnessLabel: l('اصطناعي · دقيقة', 'Synthetic · 1 min'),
                ),
        ),
        if (frame?.plot case final value?)
          Text(l('المؤشر الاصطناعي: $value', 'Synthetic indicator: $value')),
        if (frame != null && frame.rejectedAnchors > 0)
          Text(l('تم تجاوز نقطة فهرس غير سليمة',
              'An invalid index anchor was skipped')),
        if (_client != null)
          Text(_verified
              ? l('فهرس موثّق: 638 / 638', 'Verified index: 638 / 638')
              : l('نقاط محفوظة: $_saved / 638',
                  'Saved anchors: $_saved / 638')),
        if (_failed)
          Text(l('تعذّرت العملية دون نشر بيانات غير موثّقة',
              'Operation failed without publishing unverified data')),
        if ((_failed || _lost) && _failureStage != null)
          Text(
            '${l('مرحلة التشخيص', 'Diagnostic stage')}: ${_failureStage!.name}',
            key: const Key('preview34-full-context-diagnostic-stage'),
          ),
        if (_cancelled) Text(l('أُلغي الطلب', 'Request cancelled')),
        if (_lost)
          Text(l('توقف العامل. أعد الاتصال لاستعادة موضع موثّق.',
              'Worker stopped. Reconnect to restore a verified position.')),
        if (_client?.rejectedBookmark == true)
          Text(l('تعذّر التحقق من موضع الجلسة السابق.',
              'The previous position did not pass verification.')),
        if (_saveFailed)
          Text(l('الموضع صالح للعرض، لكن تعذر حفظه.',
              'Position is valid but was not saved.')),
        if (_client?.canSampleWorkerPss == true)
          PreviewAction(
            key: const Key('preview34-full-context-worker-pss'),
            label: l('قياس PSS للعامل مرة واحدة', 'Sample worker PSS once'),
            showLabel: true,
            onPressed: _pssPending ? null : () => unawaited(_sampleWorkerPss()),
          ),
        if (_pssRequested)
          Text(
            _pssPending
                ? l('جارٍ قياس العامل…', 'Sampling worker…')
                : _workerPssKib == null
                    ? l('قياس العامل غير متاح', 'Worker sample unavailable')
                    : l('PSS للعامل: $_workerPssKib KiB (عينة واحدة)',
                        'Worker PSS: $_workerPssKib KiB (one sample)'),
          ),
        if (_client != null)
          Row(children: [
            Expanded(
                child: Slider(
              key: const Key('preview34-full-context-position'),
              min: 0,
              max: 11481,
              value: _cursor.toDouble(),
              label: '$_cursor',
              divisions: 11481,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                        _cursor = value.round();
                        if (_frame?.cursor != _cursor) _frame = null;
                      }),
            )),
            Text(' $_cursor / 11481 '),
          ]),
        if (bookmark != null && frame == null)
          PreviewAction(
            key: const Key('preview34-full-context-resume'),
            label: l('استئناف من $bookmark', 'Resume at $bookmark'),
            showLabel: true,
            onPressed: _busy
                ? null
                : () => unawaited(
                    _run((generation) => _seekTo(generation, bookmark))),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            if (_client == null && !_busy)
              PreviewAction(
                  label: l('إعادة المحاولة', 'Retry'),
                  showLabel: true,
                  onPressed: () => unawaited(_run(_connect))),
            if (_client != null)
              PreviewAction(
                  key: const Key('preview34-full-context-prepare'),
                  label: l('بناء أو استئناف الفهرس', 'Build or resume index'),
                  showLabel: true,
                  onPressed: _busy ? null : () => unawaited(_run(_prepare))),
            if (_client != null)
              PreviewAction(
                  key: const Key('preview34-full-context-seek'),
                  label: l('انتقال', 'Seek'),
                  showLabel: true,
                  onPressed: _busy ? null : () => unawaited(_run(_seek))),
            if (_client?.canBookmark == true)
              PreviewAction(
                key: const Key('preview34-full-context-restart'),
                label: l('إعادة تشغيل العامل', 'Restart worker'),
                showLabel: true,
                onPressed: _busy ? null : () => unawaited(_run(_restart)),
              ),
            if (_request != null)
              PreviewAction(
                  label: l('إلغاء', 'Cancel'),
                  showLabel: true,
                  onPressed: _cancelled ? null : () => unawaited(_cancel())),
          ]),
        ),
      ],
    );
  }
}
