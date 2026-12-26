import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_ui.dart';

/// Presentation of the local worker receipt; this surface has no order API.
class Preview34QuantSessionReview extends StatelessWidget {
  const Preview34QuantSessionReview({
    super.key,
    required this.roles,
    required this.contextReceipt,
    required this.backtest,
  });

  final Map<String, Map<String, dynamic>> roles;
  final Map<String, dynamic>? contextReceipt;
  final Map<String, dynamic>? backtest;

  static const _order = [
    'chief',
    'scout',
    'rug',
    'whale',
    'sniper',
    'risk',
    'exit',
    'shill',
    'signal',
    'journal',
  ];

  static Map<String, dynamic> _map(Object? value) =>
      value is Map<String, dynamic> ? value : const {};

  static String? _figure(Object? raw) {
    if (raw is! String && raw is! num) return null;
    final value = raw.toString();
    final number = double.tryParse(value);
    if (value.length > 40 || number == null || !number.isFinite) return null;
    return value;
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final scheme = Theme.of(context).colorScheme;
    final evaluated = roles.values
        .where((row) => row['status'] == 'evaluated')
        .length;
    final blocked = roles.values
        .where((row) => row['status'] == 'blocked')
        .length;
    final chief = roles['chief'];
    final risk = roles['risk'];
    final journal = roles['journal'];
    final conflicts = _map(chief?['details'])['conflicts'];
    final veto =
        risk?['disposition'] == 'veto' &&
        _map(risk?['details'])['execution_veto'] == true;
    final chiefDecision = switch (chief?['disposition']) {
      'further_research_only' => l('بحث إضافي فقط', 'Further research only'),
      'defer' => l('تأجيل', 'Defer'),
      _ => l('لم يصدر قرار', 'No decision recorded'),
    };
    final riskReasons = <String>[
      if (risk?['reason_codes'] case final List codes)
        for (final code in codes.take(6))
          switch (code) {
            'development_only' => l(
              'بيانات تطوير فقط',
              'Development data only',
            ),
            'independent_validation_absent' => l(
              'لم يُجرَ تحقق مستقل',
              'Independent validation not performed',
            ),
            'no_execution_authority' => l(
              'لا صلاحية تنفيذ',
              'No execution authority',
            ),
            _ => l(
              'سبب آخر مسجّل في الدليل',
              'Other reason recorded in evidence',
            ),
          },
    ];
    Widget valueRow(String label, Object? raw) {
      final value = _figure(raw);
      return PreviewRow(
        title: label,
        subtitle: value ?? l('غير مسجّل', 'Not recorded'),
      );
    }

    void open(String title, List<Widget> rows) {
      unawaited(
        showPreviewPanel<void>(
          context,
          title,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final row in rows)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: row),
            ],
          ),
          fitContent: true,
        ),
      );
    }

    Widget section({
      required String id,
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
    }) => PreviewAction(
      key: Key(id),
      icon: icon,
      label: label,
      size: 48,
      showLabel: true,
      onPressed: onTap,
    );

    return WorkbenchSurface(
      key: const Key('quant-session-review'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewHeading(
            title: l('مراجعة الجلسة', 'Session review'),
            subtitle: l('سجل عامل البحث المحلي', 'Local worker receipt'),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final alias in _order)
                Builder(
                  builder: (context) {
                    final status = roles[alias]?['status'];
                    final ready = status == 'evaluated';
                    final excluded = status == 'blocked';
                    return Chip(
                      key: ValueKey('quant-session-status-$alias'),
                      avatar: Icon(
                        ready
                            ? Icons.check
                            : excluded
                            ? Icons.block
                            : Icons.more_horiz,
                        size: 16,
                      ),
                      visualDensity: VisualDensity.compact,
                      label: Text(alias.toUpperCase()),
                      backgroundColor: ready
                          ? scheme.secondaryContainer
                          : excluded
                          ? scheme.errorContainer
                          : null,
                    );
                  },
                ),
            ],
          ),
          Text(
            l(
              'تم التحليل: $evaluated · محجوب: $blocked · لم يبدأ: ${10 - evaluated - blocked}',
              'Evaluated: $evaluated · Blocked: $blocked · Not started: ${10 - evaluated - blocked}',
            ),
            key: const Key('quant-session-counts'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              section(
                id: 'quant-open-debate',
                icon: Icons.forum_outlined,
                label: l('مناظرة الوكلاء', 'Agent debate'),
                onTap: chief == null
                    ? null
                    : () => open(l('مناظرة الوكلاء', 'Agent debate'), [
                        PreviewRow(title: 'CHIEF', subtitle: chiefDecision),
                        if (conflicts is List && conflicts.isNotEmpty)
                          for (final conflict in conflicts.take(8))
                            if (_map(conflict)['support']
                                case final String support
                                when _order.contains(support))
                              if (_map(conflict)['objection']
                                  case final String objection
                                  when _order.contains(objection))
                                PreviewRow(
                                  title: support.toUpperCase(),
                                  subtitle: l(
                                    'اعتراض: ${objection.toUpperCase()}',
                                    'Objection: ${objection.toUpperCase()}',
                                  ),
                                ),
                        if (conflicts is! List || conflicts.isEmpty)
                          Text(l('لا تعارض مسجّل', 'No conflict recorded')),
                      ]),
              ),
              section(
                id: 'quant-open-risk-review',
                icon: Icons.shield_outlined,
                label: l('مراجعة المخاطر', 'Risk review'),
                onTap: risk == null
                    ? null
                    : () => open(l('مراجعة المخاطر', 'Risk review'), [
                        PreviewRow(
                          title: 'RISK',
                          subtitle: veto
                              ? l('رفض التنفيذ', 'Execution vetoed')
                              : l(
                                  'لم تُمنح صلاحية تنفيذ',
                                  'No execution permission issued',
                                ),
                        ),
                        for (final reason in riskReasons) Text(reason),
                        Text(
                          l(
                            'هذه نتيجة بحث؛ راجع التذاكر الفعلية في مكتب التداول الافتراضي.',
                            'This is a research result. Actual tickets are in Paper Desk.',
                          ),
                        ),
                      ]),
              ),
              section(
                id: 'quant-open-performance',
                icon: Icons.insights_outlined,
                label: l('تحليل الأداء', 'Performance analytics'),
                onTap: backtest == null
                    ? null
                    : () => open(l('تحليل الأداء', 'Performance analytics'), [
                        valueRow(l('الشموع', 'Candles'), backtest?['bars']),
                        valueRow(
                          l('الصفقات المغلقة', 'Closed trades'),
                          backtest?['closed_trades'],
                        ),
                        valueRow(
                          l('القيمة النهائية', 'Final equity'),
                          backtest?['final_equity'],
                        ),
                        valueRow(
                          l('صافي الربح', 'Net profit'),
                          backtest?['final_net_profit'],
                        ),
                        valueRow(
                          l('أقصى تراجع', 'Maximum drawdown'),
                          backtest?['max_drawdown'],
                        ),
                        Text(
                          l(
                            'هذه قيم موجزة لا منحنيات. تتوفر المنحنيات فقط عند تسجيل سلسلة فعلية.',
                            'These are summary values, not curves. Curves require a recorded series.',
                          ),
                        ),
                      ]),
              ),
              section(
                id: 'quant-open-journey-journal',
                icon: Icons.receipt_long_outlined,
                label: l('سجل البحث', 'Research journal'),
                onTap: journal == null
                    ? null
                    : () => open(l('سجل البحث', 'Research journal'), [
                        PreviewRow(title: 'CHIEF', subtitle: chiefDecision),
                        if (contextReceipt?['observed_through']
                            case final String stamp)
                          if (stamp.length <= 40 &&
                              DateTime.tryParse(stamp) != null)
                            WorkbenchUtcStamp(stamp),
                        if (journal['reason_codes'] case final List codes)
                          if (codes.contains('no_order_created'))
                            Text(l('لم يُنشأ أي أمر', 'No order was created')),
                      ]),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
