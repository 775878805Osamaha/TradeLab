import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pine_chart_adapter.dart';
import 'pine_editor_preview.dart';
import 'pine_models.dart';
import 'pine_replay_index_preview.dart';
import 'pine_replay_playback.dart';
import 'pine_replay_playback_preview.dart';
import 'pine_runtime_service.dart';
import 'pine_strategy_report.dart';
import 'pine_workspace.dart';
import 'pine_workspace_chart.dart';

/// Isolated, unregistered editor. The caller owns the store and offline pool;
/// no existing editor, feed, chart or order route is replaced.
class PineWorkspacePreview extends StatefulWidget {
  const PineWorkspacePreview({
    super.key,
    required this.service,
    required this.store,
    required this.symbol,
    required this.timeframe,
    required this.candles,
    this.feeds = const [],
    this.mode = PineMode.historical,
    this.cursorExclusive,
    this.replayIndexPlan,
    this.replayPlayback,
    this.onReplayFrame,
    this.navigationWitness = false,
    this.drawingWitness = false,
    this.fullChartWitness = false,
  });

  final PineRuntimeService service;
  final PineWorkspaceStore store;
  final String symbol, timeframe;
  final List<PineChartCandle> candles;
  final List<PineFeed> feeds;
  final PineMode mode;
  final int? cursorExclusive;
  final PineReplayIndexPlan? replayIndexPlan;
  final PineReplayPlaybackBinding? replayPlayback;
  final ValueChanged<PineReplayPlaybackFrame?>? onReplayFrame;
  final bool navigationWitness;
  final bool drawingWitness;
  final bool fullChartWitness;

  @override
  State<PineWorkspacePreview> createState() => _WorkspacePreviewState();
}

class _WorkspacePreviewState extends State<PineWorkspacePreview> {
  final _id = TextEditingController();
  final _title = TextEditingController();
  final _source = TextEditingController();
  final _inputs = TextEditingController(text: '{}');
  PineLaneKind _kind = PineLaneKind.indicator;
  bool _enabled = true;
  late PineWorkspaceManager _manager;
  PineWorkspaceSnapshot? _workspace;
  List<PineWorkspaceLane> _lanes = const [];
  String? _error;
  bool _saving = false;
  bool _running = false;
  int _storeRevision = 0;
  int _resultRevision = 0;
  int _replayRevision = 0;
  PineReplayPlaybackBinding? _retiredPlayback;
  PineReplayIndexPlan? _retiredIndex;
  PineReplayPlaybackFrame? _visiblePlayback;

  @override
  void initState() {
    super.initState();
    _manager = PineWorkspaceManager(widget.service);
    _restore();
  }

  @override
  void didUpdateWidget(covariant PineWorkspacePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      _manager.close();
      _manager = PineWorkspaceManager(widget.service);
    }
    if (oldWidget.service != widget.service ||
        oldWidget.symbol != widget.symbol ||
        oldWidget.timeframe != widget.timeframe ||
        oldWidget.mode != widget.mode ||
        oldWidget.cursorExclusive != widget.cursorExclusive ||
        !identical(oldWidget.replayIndexPlan, widget.replayIndexPlan) ||
        !identical(oldWidget.candles, widget.candles) ||
        !identical(oldWidget.feeds, widget.feeds) ||
        oldWidget.store != widget.store) {
      _invalidate();
    }
    if (oldWidget.symbol != widget.symbol ||
        oldWidget.timeframe != widget.timeframe ||
        oldWidget.mode != widget.mode ||
        oldWidget.service != widget.service ||
        oldWidget.store != widget.store ||
        !identical(oldWidget.candles, widget.candles) ||
        !identical(oldWidget.feeds, widget.feeds) ||
        !identical(oldWidget.replayPlayback, widget.replayPlayback)) {
      _fencePlayback(oldWidget.replayPlayback);
      _fenceIndex(oldWidget.replayIndexPlan);
    }
    if (!identical(oldWidget.replayIndexPlan, widget.replayIndexPlan)) {
      _retiredIndex = null;
    }
    if (oldWidget.store != widget.store) {
      _workspace = null;
      _clearEditor();
      _restore();
    }
  }

  void _invalidate() {
    _resultRevision++;
    _manager.invalidate();
    _lanes = const [];
    _running = false;
    _error = null;
  }

  void _fencePlayback(PineReplayPlaybackBinding? old) {
    final revision = ++_replayRevision;
    _visiblePlayback = null;
    _retiredPlayback = identical(old, widget.replayPlayback) ? old : null;
    if (old != null && widget.onReplayFrame != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && revision == _replayRevision)
          widget.onReplayFrame?.call(null);
      });
    }
  }

  void _fenceIndex(PineReplayIndexPlan? old) {
    // The host owns the plan and pins exact source, inputs and market data.
    // It must provide a fresh binding after any edit/context change.
    _retiredIndex = identical(old, widget.replayIndexPlan) ? old : null;
  }

  Future<void> _restore() async {
    final revision = ++_storeRevision;
    _saving = true;
    try {
      final value = await widget.store.load();
      if (mounted && revision == _storeRevision) {
        setState(() => _workspace = value);
      }
    } catch (error) {
      if (mounted && revision == _storeRevision) {
        setState(() => _error = 'تعذّر استعادة السكربتات: $error');
      }
    } finally {
      if (mounted && revision == _storeRevision) {
        setState(() => _saving = false);
      }
    }
  }

  void _clearEditor() {
    _id.clear();
    _title.clear();
    _source.clear();
    _inputs.text = '{}';
    _kind = PineLaneKind.indicator;
    _enabled = true;
  }

  void _select(PineWorkspaceScript script) {
    _id.text = script.id;
    _title.text = script.title;
    _source.text = script.source;
    _inputs.text = jsonEncode(script.inputs);
    _kind = script.kind;
    _enabled = script.enabled;
  }

  Future<void> _write(PineWorkspaceSnapshot Function() build) async {
    final revision = _storeRevision;
    setState(() {
      _invalidate();
      _fencePlayback(widget.replayPlayback);
      _fenceIndex(widget.replayIndexPlan);
      _saving = true;
    });
    try {
      final candidate = build();
      await widget.store.save(candidate);
      if (mounted && revision == _storeRevision) {
        setState(() => _workspace = candidate);
      }
    } catch (error) {
      if (mounted && revision == _storeRevision) {
        setState(() => _error = 'تعذّر حفظ التعديل: $error');
      }
    } finally {
      if (mounted && revision == _storeRevision) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _evaluate() async {
    final workspace = _workspace!;
    setState(() {
      _invalidate();
      _running = true;
    });
    final revision = _resultRevision;
    try {
      final outcome = await _manager.evaluate(
        workspace: workspace,
        symbol: widget.symbol,
        timeframe: widget.timeframe,
        candles: widget.candles,
        feeds: widget.feeds,
        mode: widget.mode,
        cursorExclusive: widget.cursorExclusive,
      );
      if (mounted && revision == _resultRevision) {
        setState(() => _lanes = outcome);
      }
    } on PineCancelled {
      // A superseding generation owns the result.
    } catch (error) {
      if (mounted && revision == _resultRevision) {
        setState(() => _error = 'تعذّر التنفيذ: $error');
      }
    } finally {
      if (mounted && revision == _resultRevision) {
        setState(() => _running = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = _workspace;
    final canEdit = workspace != null && !_saving;
    final binding = widget.replayPlayback;
    final persistent =
        widget.mode == PineMode.replay &&
        binding != null &&
        !identical(binding, _retiredPlayback) &&
        binding.symbol == widget.symbol &&
        binding.timeframe == widget.timeframe &&
        binding.length == widget.candles.length;
    final playbackRevision = _replayRevision;
    final batchAllowed =
        widget.mode != PineMode.replay ||
        (!persistent && widget.cursorExclusive != null);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('مساحة Pine المحلية التجريبية'),
        Text('${widget.symbol} · ${widget.timeframe}'),
        if (persistent) ...[
          PineReplayPlaybackPreview(
            binding: binding,
            onFrame: (frame) {
              if (mounted && playbackRevision == _replayRevision) {
                setState(() => _visiblePlayback = frame);
                widget.onReplayFrame?.call(frame);
              }
            },
          ),
          if (_visiblePlayback case final frame? when frame.cursor > 0)
            PineWorkspaceChart.replay(
              key: ValueKey((widget.symbol, widget.timeframe, _replayRevision)),
              playback: frame,
              supplied: widget.candles,
              navigationWitness: widget.navigationWitness,
              drawingWitness: widget.drawingWitness,
              fullWitnessLabel: widget.fullChartWitness
                  ? '${widget.symbol} · ${widget.timeframe}'
                  : null,
            ),
        ],
        if (widget.mode == PineMode.replay)
          if (widget.replayIndexPlan case final plan?
              when !identical(plan, _retiredIndex))
            PineReplayIndexPreview(
              key: ValueKey((
                widget.symbol,
                widget.timeframe,
                widget.candles,
                widget.feeds,
              )),
              plan: plan,
            ),
        if (_error case final error?) SelectableText(error),
        if (_saving || _running) const LinearProgressIndicator(),
        if (workspace == null && !_saving)
          OutlinedButton(
            onPressed: _restore,
            child: const Text('إعادة محاولة الاستعادة'),
          ),
        if (workspace != null) ...[
          for (final script in workspace.scripts)
            ListTile(
              key: ValueKey('pine-workspace-${script.id}'),
              title: Text(script.title),
              subtitle: Text(script.id),
              enabled: canEdit,
              onTap: canEdit ? () => setState(() => _select(script)) : null,
              trailing: IconButton(
                tooltip: 'إزالة السكربت',
                onPressed: canEdit
                    ? () => _write(() => workspace.remove(script.id))
                    : null,
                icon: const Icon(Icons.delete_outline),
              ),
            ),
          TextField(
            controller: _id,
            enabled: canEdit,
            decoration: const InputDecoration(labelText: 'المعرّف المحلي'),
            maxLength: 48,
          ),
          TextField(
            controller: _title,
            enabled: canEdit,
            decoration: const InputDecoration(labelText: 'اسم السكربت'),
            maxLength: 120,
          ),
          DropdownButton<PineLaneKind>(
            value: _kind,
            items: const [
              DropdownMenuItem(
                value: PineLaneKind.indicator,
                child: Text('مؤشر'),
              ),
              DropdownMenuItem(
                value: PineLaneKind.strategy,
                child: Text('استراتيجية ورقية'),
              ),
            ],
            onChanged: canEdit
                ? (kind) => setState(() => _kind = kind ?? _kind)
                : null,
          ),
          SwitchListTile(
            title: const Text('تشغيل ضمن مساحة العمل'),
            value: _enabled,
            onChanged: canEdit
                ? (enabled) => setState(() => _enabled = enabled)
                : null,
          ),
          TextField(
            controller: _source,
            enabled: canEdit,
            textDirection: TextDirection.ltr,
            minLines: 4,
            maxLines: 12,
            maxLength: 65536,
            decoration: const InputDecoration(labelText: 'Pine Script'),
          ),
          TextField(
            controller: _inputs,
            enabled: canEdit,
            maxLength: 65536,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'المدخلات (JSON)'),
          ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: canEdit ? () => setState(_clearEditor) : null,
                child: const Text('جديد'),
              ),
              OutlinedButton(
                onPressed: canEdit
                    ? () => _write(
                        () => workspace.upsert(
                          PineWorkspaceScript(
                            id: _id.text.trim(),
                            title: _title.text.trim(),
                            source: _source.text,
                            enabled: _enabled,
                            kind: _kind,
                            inputs: Map<String, Object>.from(
                              jsonDecode(_inputs.text) as Map,
                            ),
                          ),
                        ),
                      )
                    : null,
                child: const Text('حفظ'),
              ),
              if (_running)
                OutlinedButton(
                  onPressed: () => setState(_invalidate),
                  child: const Text('إلغاء'),
                )
              else
                FilledButton(
                  onPressed:
                      canEdit &&
                          batchAllowed &&
                          workspace.enabled.isNotEmpty &&
                          widget.candles.isNotEmpty
                      ? _evaluate
                      : null,
                  child: const Text('تشغيل المسارات المحفوظة'),
                ),
            ],
          ),
          if (_lanes.any((lane) => lane.run != null))
            PineWorkspaceChart(
              key: ValueKey((widget.symbol, widget.timeframe, widget.mode)),
              lanes: _lanes,
              navigationWitness: widget.navigationWitness,
              drawingWitness: widget.drawingWitness,
              fullWitnessLabel: widget.fullChartWitness
                  ? '${widget.symbol} · ${widget.timeframe}'
                  : null,
            ),
          for (final lane in _lanes) ...[
            Text(lane.script.title),
            if (lane.run case final run?) ...[
              PinePreviewOutput(result: run.result),
              if (lane.script.kind == PineLaneKind.strategy)
                _PaperStrategyPanel(result: run.result),
            ],
            if (lane.error case final error?) SelectableText('$error'),
          ],
        ],
      ],
    );
  }

  @override
  void dispose() {
    _manager.close();
    _id.dispose();
    _title.dispose();
    _source.dispose();
    _inputs.dispose();
    super.dispose();
  }
}

class _PaperStrategyPanel extends StatelessWidget {
  const _PaperStrategyPanel({required this.result});
  final PineResult result;

  @override
  Widget build(BuildContext context) {
    late final PineStrategyReport? report;
    try {
      report = PineStrategyReport.fromResult(result);
    } on FormatException {
      return const Text('سجل المحاكاة غير مكتمل');
    }
    if (report == null) return const Text('لا توجد إغلاقات مؤكدة بعد');
    final finalPoint = report.equity.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('نتائج المحاكاة عند إغلاق الشموع'),
        Text(
          'الإغلاقات: ${report.closed.length} · التعبئات: ${report.fills.length}',
        ),
        Text('حقوق الحساب: ${finalPoint.equity}'),
        Text(
          'المحقق: ${finalPoint.netProfit} · المفتوح: ${finalPoint.openProfit}',
        ),
        Semantics(
          label: 'منحنى حقوق الحساب عند الإغلاق',
          child: SizedBox(
            width: double.infinity,
            height: 96,
            child: CustomPaint(
              painter: _EquityPainter(
                report.equity,
                Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EquityPainter extends CustomPainter {
  const _EquityPainter(this.points, this.color);
  final List<PineEquityPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.width < 8 || size.height < 8) return;
    // Only rendering uses doubles; displayed and exported receipts keep the
    // broker's decimal values. Missing/nonfinite data are not rendered.
    final samples = points.map((row) => double.tryParse(row.equity)).toList();
    if (samples.any((value) => value == null || !value.isFinite)) return;
    final numeric = samples.cast<double>();
    final low = numeric.reduce(math.min);
    final high = numeric.reduce(math.max);
    final range = high - low;
    final start = points.first.timeUtcMs;
    final duration = points.last.timeUtcMs - start;
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final line = Path();
    for (var i = 0; i < points.length; i++) {
      final x = duration == 0
          ? size.width / 2
          : 4 + (points[i].timeUtcMs - start) / duration * (size.width - 8);
      final y = range == 0
          ? size.height / 2
          : 4 + (high - numeric[i]) / range * (size.height - 8);
      if (i == 0) {
        line.moveTo(x, y);
      } else {
        line.lineTo(x, y);
      }
    }
    if (points.length == 1) {
      canvas.drawCircle(Offset(size.width / 2, size.height / 2), 2, pen);
    } else {
      canvas.drawPath(line, pen);
    }
  }

  @override
  bool shouldRepaint(covariant _EquityPainter oldDelegate) =>
      !identical(points, oldDelegate.points) || color != oldDelegate.color;
}
