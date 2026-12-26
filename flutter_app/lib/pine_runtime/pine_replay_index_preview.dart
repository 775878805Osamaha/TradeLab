import 'dart:async';

import 'package:flutter/material.dart';

import 'pine_replay_process.dart';

/// Host-owned plan for the isolated editor. The returned child must already
/// have opened the exact approved inputs and use an authenticated private
/// checkpoint store. It must not be the worker serving the visible cursor.
final class PineReplayIndexPlan {
  PineReplayIndexPlan({
    required this.openPrivateWorker,
    required Iterable<int> checkpoints,
    this.allowFastInspection = false,
    this.allowDeepAudit = false,
  }) : checkpoints = List.unmodifiable(checkpoints) {
    if (this.checkpoints.isEmpty ||
        this.checkpoints.first <= 0 ||
        Iterable<int>.generate(this.checkpoints.length - 1)
            .any((i) => this.checkpoints[i] >= this.checkpoints[i + 1])) {
      throw ArgumentError('Expected a positive ascending checkpoint plan');
    }
  }

  final Future<PineReplayProcess> Function() openPrivateWorker;
  final List<int> checkpoints;
  final bool allowFastInspection;
  final bool allowDeepAudit;
}

/// Explicitly mounted in the experimental workspace only. Progress contains
/// counts, never results from future bars. Cancellation retires the child and
/// closes the generation; a new attempt gets a fresh child.
class PineReplayIndexPreview extends StatefulWidget {
  const PineReplayIndexPreview({super.key, required this.plan});

  final PineReplayIndexPlan plan;

  @override
  State<PineReplayIndexPreview> createState() => _PineReplayIndexPreviewState();
}

enum _ReplayIndexAction { prepare, inspect, audit }

class _PineReplayIndexPreviewState extends State<PineReplayIndexPreview> {
  PineReplayProcess? _child;
  Future<void>? _job;
  int _generation = 0;
  int _completed = 0;
  bool _running = false;
  bool _stopping = false;
  int? _verified;
  int? _candidates;
  _ReplayIndexAction _action = _ReplayIndexAction.prepare;
  int? _auditTotal;
  int _auditRejected = 0;
  bool _auditFinished = false;
  String? _notice;

  @override
  void didUpdateWidget(covariant PineReplayIndexPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.plan, widget.plan)) {
      unawaited(_retire());
      _completed = 0;
      _verified = null;
      _candidates = null;
      _action = _ReplayIndexAction.prepare;
      _auditTotal = null;
      _auditRejected = 0;
      _auditFinished = false;
      _notice = null;
      _running = false;
      _stopping = false;
    }
  }

  void _start({_ReplayIndexAction action = _ReplayIndexAction.prepare}) {
    if (_job != null) return;
    final pending = _run(action);
    _job = pending;
    unawaited(
      pending.whenComplete(() {
        if (identical(_job, pending)) _job = null;
        if (mounted) setState(() {});
      }),
    );
  }

  Future<void> _run(_ReplayIndexAction action) async {
    final plan = widget.plan;
    final revision = ++_generation;
    setState(() {
      _notice = null;
      _verified = null;
      _completed = 0;
      _running = true;
      _action = action;
      _auditTotal = null;
      _auditRejected = 0;
      _auditFinished = false;
      _candidates = null;
    });
    PineReplayProcess? child;
    try {
      child = await plan.openPrivateWorker();
      if (!mounted || revision != _generation) return;
      _child = child;
      if (action == _ReplayIndexAction.inspect) {
        final candidates = await child.inspectIndex();
        if (mounted && revision == _generation) {
          setState(() => _candidates = candidates);
        }
        return;
      }
      if (action == _ReplayIndexAction.audit) {
        final result = await child.auditIndex(
          onProgress: (checked, total, rejected) {
            if (mounted && revision == _generation) {
              setState(() {
                _completed = checked;
                _auditTotal = total;
                _auditRejected = rejected;
              });
            }
          },
        );
        if (mounted && revision == _generation) {
          setState(() {
            _completed = result.checked;
            _auditTotal = result.checked;
            _auditRejected = result.rejected;
            _auditFinished = true;
          });
        }
        return;
      }
      final result = await child.prepareIndex(
        plan.checkpoints,
        onProgress: (completed, _) {
          if (mounted && revision == _generation) {
            setState(() => _completed = completed);
          }
        },
      );
      if (mounted && revision == _generation) {
        setState(() {
          if (result['ok'] == true) _verified = _completed;
          _notice = result['ok'] == true
              ? 'اكتمل إعداد فهرس Replay'
              : 'لم يكتمل إعداد الفهرس';
        });
      }
    } on Object {
      if (mounted && revision == _generation) {
        setState(() => _notice = 'توقف عامل الفهرسة. يمكنك المحاولة مجددًا.');
      }
    } finally {
      if (identical(_child, child)) _child = null;
      await _close(child);
      if (mounted && revision == _generation) {
        setState(() => _running = false);
      }
    }
  }

  static Future<void> _close(PineReplayProcess? child) async {
    try {
      await child?.dispose();
    } on Object {
      // The generation is already invalid. Never reuse a failed child.
    }
  }

  Future<void> _retire() {
    _generation++;
    final child = _child;
    _child = null;
    return _close(child);
  }

  Future<void> _cancel() async {
    final retired = _retire();
    final revision = _generation;
    setState(() {
      _running = false;
      _stopping = true;
      _notice = _action == _ReplayIndexAction.prepare
          ? 'أُلغيت الفهرسة'
          : 'أُلغي فحص الفهرس';
    });
    await retired;
    await _job;
    if (mounted && revision == _generation) {
      setState(() => _stopping = false);
    }
  }

  @override
  void dispose() {
    unawaited(_retire());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.plan.checkpoints.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_running) ...[
          LinearProgressIndicator(
            value: switch (_action) {
              _ReplayIndexAction.inspect => null,
              _ReplayIndexAction.audit => switch (_auditTotal) {
                final n? when n > 0 => _completed / n,
                _ => null,
              },
              _ReplayIndexAction.prepare => _completed / total,
            },
          ),
          switch (_action) {
            _ReplayIndexAction.inspect => const Text('جارٍ فحص دليل الفهرس'),
            _ReplayIndexAction.audit => Text(
              'التدقيق العميق: $_completed من ${_auditTotal ?? "…"}، المرفوضة: $_auditRejected',
            ),
            _ReplayIndexAction.prepare => Text(
              'نقاط الحالة المحفوظة: $_completed / $total',
            ),
          },
        ],
        if (_candidates case final count?)
          Text('النقاط المدرجة في الدليل المصدّق: $count (دون فحص الحالة)'),
        if (_verified case final count?)
          Text('نقاط الحالة المتحقق منها: $count / $total'),
        if (_auditFinished)
          Text('نتيجة التدقيق: $_completed نقطة، المرفوضة: $_auditRejected'),
        if (_notice case final notice?) Text(notice),
        if (widget.plan.allowFastInspection && !_running)
          TextButton(
            onPressed: _stopping || _job != null
                ? null
                : () => _start(action: _ReplayIndexAction.inspect),
            child: const Text('فحص فهرس Replay سريعًا'),
          ),
        if (widget.plan.allowDeepAudit && !_running)
          TextButton(
            onPressed: _stopping || _job != null
                ? null
                : () => _start(action: _ReplayIndexAction.audit),
            child: const Text('تدقيق نقاط Replay دون تعديل'),
          ),
        OutlinedButton(
          onPressed: _stopping || (!_running && _job != null)
              ? null
              : (_running ? _cancel : _start),
          child: Text(
            _running
                ? (_action != _ReplayIndexAction.prepare
                      ? 'إلغاء فحص الفهرس'
                      : 'إلغاء الفهرسة')
                : _verified != null
                ? 'إعادة التحقق من الفهرس'
                : 'إعداد فهرس Replay',
          ),
        ),
      ],
    );
  }
}
