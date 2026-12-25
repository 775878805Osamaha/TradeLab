import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import 'preview34_quant_forward_receipt.dart';
import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_risk_receipt.dart';
import 'preview34_quant_role_receipt.dart';
import 'preview34_quant_scout_receipt.dart';

/// A read-only reconciliation of existing local receipts. A digest binds
/// records to one another, it does not authenticate their producer.
final class Ep40ResearchBoundary {
  const Ep40ResearchBoundary._(this.symbol, this.interval, this.contextBars,
      this.evaluationBars, this.open, this.end, this.recordedVeto);
  final String symbol, interval;
  final int contextBars, evaluationBars;
  static const embargoBars = 5;
  final DateTime open, end;
  final bool recordedVeto;

  static Ep40ResearchBoundary check(QuantIntentReceipt parent,
      QuantRoleReceipt timeline, String scoutWire, String forwardWire, String? riskWire) {
    Never invalid() => throw const FormatException('Unlinked development evidence');
    if (timeline.state != 'complete' || timeline.stages.length != 4 ||
        timeline.experiment != parent.experiment || parent.status != 'BACKTESTED') {
      invalid();
    }
    final scout = QuantScoutReceipt.parse(scoutWire, parent, timeline);
    final forward = QuantForwardReceipt.parse(forwardWire, parent);
    if (riskWire != null) QuantRiskReceipt.parse(riskWire, parent);
    final evaluation = forward.bars;
    if (evaluation == null) invalid();
    final split = forward.totalBars ~/ 2;
    final dataset = jsonDecode(jsonDecode(scoutWire)['witness'] as String) as Map;
    final start = DateTime.parse(dataset['open'] as String);
    final end = DateTime.parse(scout.close);
    final delta = end.difference(start).inMicroseconds;
    final perBar = delta ~/ forward.totalBars;
    if (dataset['bars'] != forward.totalBars ||
        delta <= 0 || delta % forward.totalBars != 0 ||
        start.microsecondsSinceEpoch % 1000 != 0 || perBar % 60000000 != 0 ||
        forward.end != end || forward.open != end.subtract(Duration(microseconds: perBar * evaluation)) ||
        evaluation != forward.totalBars - split - embargoBars) {
      invalid();
    }

    // Python role_runtime._record uses sorted ASCII keys and compact JSON.
    // The scout parser already binds the full phase 1 witness to phase 0.
    void bind(int phase, String field, String digest) {
      final row = timeline.stages[phase];
      final previous = phase == 0 ? parent.experiment : timeline.stages[phase - 1].digest;
      final wire = jsonEncode({
        if (phase != 0) field: digest,
        'intent': parent.experiment,
        'phase': phase,
        if (phase == 0) field: digest,
        'previous': previous,
        'status': row.status,
      });
      if (sha256.convert(utf8.encode(wire)).toString() != row.digest) invalid();
    }
    bind(0, 'plan_sha256', parent.plan);
    bind(2, 'adapter_sha256', parent.digest);
    bind(3, 'adapter_sha256', jsonDecode(forwardWire)['sha256'] as String);
    return Ep40ResearchBoundary._(scout.symbol, scout.frame, split,
        evaluation, forward.open, forward.end, riskWire != null);
  }
}

class Ep40BoundaryButton extends StatefulWidget {
  const Ep40BoundaryButton({super.key, required this.arabic, required this.read});
  final bool arabic;
  final Future<Ep40ResearchBoundary> Function() read;
  @override
  State<Ep40BoundaryButton> createState() => _BoundaryState();
}

class _BoundaryState extends State<Ep40BoundaryButton> with WidgetsBindingObserver {
  bool _busy = false, _failed = false;
  Ep40ResearchBoundary? _report;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || !mounted) return;
    _generation++;
    setState(() {
      _busy = _failed = false;
      _report = null;
    });
  }

  Future<void> _check() async {
    if (_busy) return;
    final stamp = ++_generation;
    setState(() {
      _busy = true;
      _failed = false;
      _report = null;
    });
    Ep40ResearchBoundary? result;
    try {
      result = await widget.read();
    } on Object {
      // Never expose receipt bodies, IDs or storage exceptions.
      result = null;
    }
    if (!mounted || stamp != _generation) return;
    setState(() {
      _busy = false;
      _failed = result == null;
      _report = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    String l(String ar, String en) => widget.arabic ? ar : en;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        key: const Key('ep40-reconcile'),
        onPressed: _busy ? null : _check,
        icon: const Icon(Icons.fact_check_outlined),
        label: Text(l('تحقّق من فترات التجربة', 'Check experiment windows')),
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_failed) Text(l('تعذّر مطابقة السجلات. راجع تقارير السوق والاختبار والتقييم المحفوظة.',
          'Receipts could not be matched. Check the saved scout, backtest and evaluation reports.'),
          key: const Key('ep40-reconcile-failed')),
      if (r != null) ...[
        Text('${r.symbol} · ${r.interval} · UTC',
            key: const Key('ep40-reconciled'), textDirection: TextDirection.ltr),
        Text(l('السياق ${r.contextBars} · الاستبعاد 5 · التقييم ${r.evaluationBars}',
            'Context ${r.contextBars} · Excluded 5 · Evaluation ${r.evaluationBars}')),
        Text(l('بداية التقييم', 'Evaluation start')),
        Text(r.open.toIso8601String(), textDirection: TextDirection.ltr),
        Text(l('النهاية غير المشمولة', 'End exclusive')),
        Text(r.end.toIso8601String(), textDirection: TextDirection.ltr),
        Text(l('اطّلع الاختبار الأول على كامل الفترة. هذه مقارنة تطوير داخلية.',
            'The first backtest saw the full period. This is an internal development check.')),
        Text(r.recordedVeto
            ? l('رفض المخاطر مسجّل. التنفيذ محظور.', 'Risk veto recorded. Execution blocked.')
            : l('مراجعة المخاطر غائبة. التنفيذ محظور.', 'Risk review missing. Execution blocked.')),
      ],
    ]);
  }
}
