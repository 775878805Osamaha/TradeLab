import 'package:flutter/material.dart';

import '../pine_runtime/pine_strategy_report.dart';
import 'preview34_ui.dart';

class PreviewMonthlyRiskDetails extends StatelessWidget {
  const PreviewMonthlyRiskDetails(this.data, {super.key});
  final PineMonthlyRisk? data;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => previewLabel(context, ar, en);
    String day(int utc) => DateTime.fromMillisecondsSinceEpoch(utc, isUtc: true)
        .toIso8601String()
        .split('T')
        .first;
    String fixedRatio(double? value) {
      if (value == null) return '—';
      if (value == 0) return '0.0000';
      return value.abs() < .00005
          ? value.toStringAsPrecision(4)
          : value.toStringAsFixed(4);
    }

    final risk = data;
    final range = risk == null
        ? null
        : '${day(risk.firstUtcMs)} — ${day(risk.endUtcMs)} UTC';
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (risk != null) ...[
            PreviewRow(
              title: tr('الفترة المؤهلة', 'Qualified period'),
              subtitle: range,
            ),
            PreviewRow(
              key: const Key('strategy-monthly-sharpe'),
              title: tr('نسبة شارب الشهرية', 'Monthly Sharpe'),
              subtitle: fixedRatio(risk.sharpe),
            ),
            PreviewRow(
              key: const Key('strategy-monthly-sortino'),
              title: tr('نسبة سورتينو الشهرية', 'Monthly Sortino'),
              subtitle: fixedRatio(risk.sortino),
            ),
          ],
          const SizedBox(height: 8),
          _RiskNotice(risk == null
              ? tr(
                  'لا تتوفر نتيجتان شهريتان متتاليتان بحدود UTC مؤكدة وبدون فجوات.',
                  'Two consecutive complete UTC months with verified boundaries and no data gaps are needed.')
              : tr(
                  'محاكاة محلية بعائد مرجعي ٢٪ سنويًا. لا تُقدَّر الشهور الناقصة ولا يُنشر مقياس إن كان المقام صفرًا.',
                  'Local simulation with a 2% annual benchmark. Partial months are excluded, and zero denominators remain unavailable.')),
        ],
      ),
    );
  }
}

class _RiskNotice extends StatelessWidget {
  const _RiskNotice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.layer,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: TextStyle(color: p.muted)),
    );
  }
}
