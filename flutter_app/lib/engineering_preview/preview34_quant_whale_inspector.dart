import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_whale_evidence.dart';
import 'preview34_ui.dart';

class QuantWhaleInspector extends StatefulWidget {
  const QuantWhaleInspector({super.key, this.onEvidence});
  final ValueChanged<QuantWhaleEvidence?>? onEvidence;
  @override
  State<QuantWhaleInspector> createState() => _QuantWhaleInspectorState();
}

class _QuantWhaleInspectorState extends State<QuantWhaleInspector> {
  final _input = TextEditingController();
  final _pin = TextEditingController();
  QuantWhaleEvidence? evidence;
  int _inspectedMs = 0;
  bool open = false;
  bool invalid = false;
  void _clear() {
    if (evidence == null && !invalid) return;
    widget.onEvidence?.call(null);
    setState(() {
      evidence = null;
      invalid = false;
    });
  }

  void _verify() {
    FocusScope.of(context).unfocus();
    try {
      final verified = QuantWhaleEvidence.parse(
        _input.text,
        expectedDigest: _pin.text.trim(),
      );
      _pin.clear();
      _input.clear();
      setState(() {
        evidence = verified;
        _inspectedMs = DateTime.now().millisecondsSinceEpoch;
        invalid = false;
      });
      widget.onEvidence?.call(verified);
    } on Object {
      widget.onEvidence?.call(null);
      setState(() {
        evidence = null;
        invalid = true;
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final result = evidence;
    String utc(int ms) => ms <= 8640000000000000
        ? DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String()
        : '$ms ms UTC';
    Widget exactShare(String title, BigInt amount, BigInt supply) =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('$amount / $supply', textDirection: TextDirection.ltr),
          ),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      PreviewAction(
        key: const Key('quant-whale-open'),
        label: l(
            'تدقيق تركّز حسابات التوكن', 'Audit captured token concentration'),
        icon: Icons.expand_more,
        showLabel: true,
        selected: open,
        onPressed: () {
          widget.onEvidence?.call(null);
          if (open) {
            FocusScope.of(context).unfocus();
            _input.clear();
            _pin.clear();
          }
          setState(() {
            open = !open;
            invalid = false;
            evidence = null;
          });
        },
      ),
      if (open) ...[
        Text(l('لقطة بحثية فقط، ليست فحصًا مباشرًا. البصمة لا توثّق المصدر.',
            'Research capture, not a live scan. A fingerprint does not authenticate the source.')),
        TextField(
          key: const Key('quant-whale-pin'),
          controller: _pin,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 64,
          onChanged: (_) => _clear(),
          decoration: InputDecoration(
              labelText: l('بصمة الدليل المحتفظ بها',
                  'Independently retained evidence fingerprint')),
        ),
        TextField(
          key: const Key('quant-whale-paste'),
          controller: _input,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 2,
          maxLines: 3,
          maxLength: QuantWhaleEvidence.maxBytes,
          onChanged: (_) => _clear(),
          decoration: InputDecoration(
              labelText:
                  l('ألصق دليل أداة التدقيق', 'Paste CLI audit evidence')),
        ),
        OutlinedButton(
          key: const Key('quant-whale-verify'),
          onPressed: _verify,
          child: Text(l('تحقّق للعرض فقط', 'Verify for viewing only')),
        ),
        if (invalid)
          Text(
              l('الدليل غير مطابق أو غير صالح.',
                  'Evidence did not match or was invalid.'),
              key: const Key('quant-whale-invalid')),
        if (result != null)
          WorkbenchSurface(
            highlight: true,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  l('دليل تركّز بحثي فقط؛ لا إذن تداول.',
                      'Research concentration evidence only. No trading authority.'),
                  key: const Key('quant-whale-result')),
              Text(l(
                  '${result.cluster} · ${result.source} · الخانة ${result.slot}',
                  '${result.cluster} · ${result.source} · Slot ${result.slot}')),
              Text(l('وقت التقييم UTC', 'Evaluation time UTC')),
              WorkbenchUtcStamp(utc(result.evaluatedMs)),
              Text(l(
                  'عمر أقدم لقطة وقت التقييم ${result.oldestAgeAtEvaluationMs} من ${result.maxAgeMs} مللي ثانية.',
                  'Oldest capture at evaluation ${result.oldestAgeAtEvaluationMs} of ${result.maxAgeMs} ms.')),
              Text(
                switch (result.ageAtInspection(_inspectedMs)) {
                  WhaleInspectionAge.evaluationAhead => l(
                      'وقت التقييم يتجاوز ساعة الجهاز عند الفحص. راجع توقيت المصدر.',
                      'Evaluation was ahead of the device clock at inspection. Check the source time.'),
                  WhaleInspectionAge.historical => l(
                      'لقطة تاريخية تجاوزت مهلة الصلاحية عند الفحص.',
                      'Historical capture outside its age window at inspection.'),
                  WhaleInspectionAge.withinWindow => l(
                      'ضمن المهلة عند الفحص فقط. لا يوجد تحديث مباشر.',
                      'Within the age window at inspection only. No live updates.'),
                },
                key: const Key('quant-whale-age'),
              ),
              Text(l(
                  'الحسابات المرصودة: ${result.rows} من حد 20 · المنازل العشرية: ${result.decimals}',
                  'Observed accounts: ${result.rows} of cap 20 · Decimals: ${result.decimals}')),
              exactShare(l('رصيد الحسابات المرصودة', 'Observed ranked balance'),
                  result.rankTotal, result.supply),
              exactShare(l('أكبر حساب مرصود', 'Largest observed account'),
                  result.largestAccount, result.supply),
              exactShare(l('المعروض خارج العينة', 'Supply outside observation'),
                  result.unaccounted, result.supply),
              if (result.largestGroup case final BigInt amount)
                exactShare(
                    l('أكبر تجمّع سلطة SPL مرصود',
                        'Largest observed SPL authority group'),
                    amount,
                    result.supply)
              else
                Text(
                    result.missingRows == null
                        ? l('لقطة مجموعات السلطات غير مرفقة.',
                            'Authority group evidence not supplied.')
                        : l('التجميع محجوب: ${result.missingRows} حسابات مطلوبة غير متاحة.',
                            'Grouping withheld: ${result.missingRows} requested accounts missing.'),
                    key: const Key('quant-whale-unavailable')),
              Text(l(
                  'النسب بوحدات خام؛ لا تثبت المالك المستفيد أو حصة المطوّر أو تدفّق المحافظ أو سلامة التوكن.',
                  'Ratios use raw units. Beneficial ownership, developer share, wallet flow and token safety are unknown.')),
            ]),
          ),
      ],
    ]);
  }
}
