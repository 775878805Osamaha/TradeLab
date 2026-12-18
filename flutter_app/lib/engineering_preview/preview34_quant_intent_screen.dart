import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_ui.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_quant_risk_screen.dart';
import 'preview34_quant_scout_screen.dart';
import 'preview34_quant_forward_screen.dart';
import 'preview34_quant_role_receipt.dart';

class Preview34QuantIntentScreen extends StatefulWidget {
  const Preview34QuantIntentScreen({
    super.key,
    this.storage = const FlutterSecureStorage(),
    this.diagnosticsInitiallyOpen = false,
  });

  static const storageKey = 'tradelab-quant-intent-receipt-v1';
  static const timelineKey = 'tradelab-quant-role-timeline-v1';
  final FlutterSecureStorage storage;
  final bool diagnosticsInitiallyOpen;

  @override
  State<Preview34QuantIntentScreen> createState() => _IntentState();
}

class _IntentState extends State<Preview34QuantIntentScreen> {
  final _input = TextEditingController();
  QuantIntentReceipt? _receipt;
  QuantRoleReceipt? _timeline;
  var _busy = true;
  (String, String)? _expandedRole;
  late bool _diagnostics = widget.diagnosticsInitiallyOpen;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    QuantRoleReceipt? timeline;
    var timelineReadError = false;
    try {
      final text = await widget.storage.read(
        key: Preview34QuantIntentScreen.timelineKey,
      );
      timeline = text == null ? null : QuantRoleReceipt.parse(text);
    } on Object {
      timelineReadError = true;
    }
    try {
      final text = await widget.storage.read(
        key: Preview34QuantIntentScreen.storageKey,
      );
      final receipt = text == null ? null : QuantIntentReceipt.parse(text);
      if (mounted)
        setState(() {
          _receipt = receipt;
          _timeline = timeline;
          if (timelineReadError) _error = 'read';
          _busy = false;
        });
    } on Object {
      if (mounted)
        setState(() {
          _busy = false;
          _error = 'read';
          _timeline = timeline;
        });
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final QuantIntentReceipt receipt;
    try {
      receipt = QuantIntentReceipt.parse(_input.text);
    } on Object {
      setState(() => _error = 'invalid');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.storage.write(
        key: Preview34QuantIntentScreen.storageKey,
        value: receipt.envelope,
      );
      if (!mounted) return;
      _input.clear();
      setState(() {
        _receipt = receipt;
        _busy = false;
      });
    } on Object {
      if (mounted)
        setState(() {
          _error = 'write';
          _busy = false;
        });
    }
  }

  Future<void> _saveTimeline() async {
    if (_busy) return;
    final QuantRoleReceipt timeline;
    try {
      timeline = QuantRoleReceipt.parse(_input.text);
    } on Object {
      setState(() => _error = 'invalid');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.storage.write(
        key: Preview34QuantIntentScreen.timelineKey,
        value: timeline.envelope,
      );
      if (!mounted) return;
      _input.clear();
      setState(() {
        _timeline = timeline;
        _busy = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _error = 'write';
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final receipt = _receipt;
    final run = receipt?.backtest;
    Widget detail(String label, Object value) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              SelectableText('$value', textDirection: TextDirection.ltr),
            ],
          ),
        );
    final timeline = _timeline;
    String role(String key) => switch (key) {
          'chief_of_staff' => l('مدير البحث', 'Chief of Staff'),
          'market_scout' => l('مستكشف السوق', 'Market Scout'),
          'strategy_researcher' =>
            l('باحث الاستراتيجية', 'Strategy Researcher'),
          'independent_validator' =>
            l('المدقق المستقل', 'Independent Validator'),
          'portfolio_manager' => l('مدير المحفظة', 'Portfolio Manager'),
          'risk_officer' => l('مسؤول المخاطر', 'Risk Officer'),
          _ => l('منفذ التداول الافتراضي', 'Paper Execution Trader'),
        };
    String task(String key) => switch (key) {
          'verify_intent' => l('فحص خطة التجربة', 'Check experiment plan'),
          'inspect_confirmed_market' => l(
              'فحص الشموع المؤكدة',
              'Inspect confirmed candles',
            ),
          'compile_and_backtest' => l(
              'ترجمة Pine واختبارها',
              'Compile and backtest Pine',
            ),
          _ =>
            l('تشخيص تطوير على نافذة لاحقة', 'Forward development diagnostic'),
        };
    final palette = PreviewPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final linked =
        receipt != null && receipt.experiment == timeline?.experiment;
    final state = switch (receipt?.status) {
      'BACKTESTED' =>
        l('اكتمل اختبار التطوير', 'Development backtest completed'),
      'COMPILE_REJECTED' => l('لم يجتز الترجمة', 'Compilation not accepted'),
      null => _busy
          ? l('جارٍ فتح البحث المحفوظ…', 'Opening saved research…')
          : l('لا يوجد اختبار بحثي محفوظ', 'No saved research backtest'),
      _ => l('لم يكتمل الاختبار', 'Backtest not completed'),
    };
    Widget section(String ar, String en) => Text(l(ar, en),
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800));
    Widget metric(String label, Object value) => ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 94),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: palette.muted, fontSize: 12)),
            Text('$value',
                textDirection: TextDirection.ltr,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ]),
        );
    Widget countTrack(String label, int value, int peak, Color color) =>
        Padding(
          padding: const EdgeInsets.only(top: 9),
          child: Semantics(
            label: '$label: $value',
            child: ExcludeSemantics(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$label · $value'),
                const SizedBox(height: 3),
                DecoratedBox(
                  decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(4)),
                  child: SizedBox(
                    height: 5,
                    width: double.infinity,
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: peak == 0 ? 0 : value / peak,
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(4))),
                    ),
                  ),
                ),
              ],
            )),
          ),
        );
    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        backgroundColor: palette.surface,
        actions: [
          if (receipt != null && receipt.status == 'BACKTESTED')
            IconButton(
              key: const Key('quant-forward-open'),
              tooltip: l('تشخيص التطوير على نافذة لاحقة',
                  'Forward development diagnostic'),
              icon: TradeVectorIcon(TradeGlyph.research, color: scheme.primary),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                    builder: (_) => QuantForwardScreen(
                          backtest: receipt,
                          storage: widget.storage,
                        )),
              ),
            ),
          if (receipt != null)
            IconButton(
              key: const Key('quant-risk-open'),
              tooltip: l('مراجعة المخاطر البحثية', 'Research risk review'),
              icon: TradeVectorIcon(TradeGlyph.shield, color: scheme.primary),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                    builder: (_) => QuantRiskScreen(
                          backtest: receipt,
                          storage: widget.storage,
                        )),
              ),
            ),
        ],
        title: Text(l('لوحة البحث الكمي', 'Quant research dashboard')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(WorkbenchSpace.inset),
        children: [
          if (_diagnostics)
            ..._diagnosticsSection(
                context, receipt, timeline, detail, role, task),
          WorkbenchSurface(
            highlight: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('اختبار الاستراتيجية', 'Strategy backtest'),
                const SizedBox(height: 8),
                Text(state,
                    key: const Key('quant-intent-status'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                    l('بيانات تطوير محلية من Binance Spot؛ لا تحقق مستقل أو أهلية تداول.',
                        'Local Binance Spot development data; no independent validation or trading eligibility.'),
                    style: TextStyle(color: palette.muted)),
                if (_busy) const LinearProgressIndicator(),
                if (run != null) ...[
                  const SizedBox(height: 14),
                  Wrap(spacing: 14, runSpacing: 9, children: [
                    metric(l('الشموع', 'Candles'), run['bars']!),
                    metric(l('الصفقات المغلقة', 'Closed trades'),
                        run['closed_trades']!),
                    metric(l('صافي الربح', 'Net profit'),
                        run['final_net_profit']!),
                    metric(l('أقصى تراجع', 'Maximum drawdown'),
                        run['max_drawdown']!),
                    metric(l('حقوق الحساب النهائية', 'Final equity'),
                        run['final_equity']!),
                    metric(l('الربح المفتوح', 'Open profit'),
                        run['final_open_profit']!),
                  ]),
                  const SizedBox(height: 14),
                  Builder(builder: (_) {
                    final fills = run['fills']! as int;
                    final closes = run['closed_trades']! as int;
                    final peak = fills > closes ? fills : closes;
                    return Column(
                      key: const Key('quant-execution-count-chart'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        section('النشاط المسجّل', 'Recorded activity'),
                        countTrack(
                            l('عمليات التنفيذ المحاكاة', 'Simulated fills'),
                            fills,
                            peak,
                            scheme.primary),
                        countTrack(l('صفقات مغلقة', 'Closed trades'), closes,
                            peak, scheme.tertiary),
                      ],
                    );
                  }),
                ],
              ],
            ),
          ),
          const SizedBox(height: WorkbenchSpace.gap),
          WorkbenchSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l('حالة الوكلاء في التجربة', 'Experiment agent status'),
                    key: const Key('quant-timeline-heading'),
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                if (!linked)
                  Text(timeline == null
                      ? l('لا يوجد سجل مرتبط بعد.',
                          'No linked agent receipt yet.')
                      : l('سجل محفوظ دون اختبار مطابق في هذه اللوحة.',
                          'A receipt is saved but not linked to this backtest.')),
                if (linked) ...[
                  Text(l('أدوار لم تُشغّل', 'Roles not run'),
                      style: TextStyle(color: palette.muted)),
                  for (final id in QuantRoleReceipt.roles)
                    Builder(builder: (_) {
                      final steps = timeline!.stages
                          .where((entry) => entry.role == id)
                          .toList(growable: false);
                      final identity = (timeline.envelope, id);
                      final selected = _expandedRole == identity;
                      final rejected = steps
                          .any((entry) => entry.status.endsWith('REJECTED'));
                      final color = rejected
                          ? scheme.error
                          : steps.isEmpty
                              ? palette.muted
                              : scheme.primary;
                      final label = rejected
                          ? l('مرفوض', 'Rejected')
                          : steps.isEmpty
                              ? l('لم يُشغّل', 'Not run')
                              : l('له مراحل مسجّلة', 'Recorded stages');
                      final summary = ConstrainedBox(
                        constraints: const BoxConstraints(
                            minHeight: WorkbenchSpace.target),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Wrap(
                                spacing: 8,
                                runSpacing: 3,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(role(id),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                        color: color.withValues(alpha: .10),
                                        borderRadius: BorderRadius.circular(5)),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text(label,
                                          style: TextStyle(color: color)),
                                    ),
                                  ),
                                ]),
                          ),
                        ),
                      );
                      return Column(
                        key: ValueKey('quant-role-state-$id'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (steps.isEmpty)
                            summary
                          else
                            Semantics(
                              button: true,
                              expanded: selected,
                              child: Material(
                                color: selected
                                    ? scheme.surfaceContainerHigh
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(7),
                                child: InkWell(
                                  key: ValueKey('quant-role-toggle-$id'),
                                  borderRadius: BorderRadius.circular(7),
                                  onTap: () => setState(() {
                                    _expandedRole = selected ? null : identity;
                                  }),
                                  child: summary,
                                ),
                              ),
                            ),
                          if (selected && steps.isNotEmpty)
                            Padding(
                              padding: const EdgeInsetsDirectional.fromSTEB(
                                  16, 4, 8, 10),
                              child: Column(
                                key: ValueKey('quant-role-steps-$id'),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final step in steps)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 5),
                                      child: Text(
                                          '${task(step.task)} · ${switch (step.status) {
                                        'accepted' =>
                                          l('قُبلت الخطة', 'Plan accepted'),
                                        'observed' => l('تم الرصد', 'Observed'),
                                        'BACKTESTED' => l('اكتمل الاختبار',
                                            'Backtest completed'),
                                        'DEVELOPMENT_DIAGNOSTIC' => l(
                                            'تشخيص تطوير فقط',
                                            'Development diagnostic only'),
                                        _ => l('لم يجتز الفحص', 'Not accepted'),
                                      }}'),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      );
                    }),
                  if (timeline!.stages.length >= 2)
                    PreviewAction(
                      key: const Key('quant-scout-open'),
                      label:
                          l('عرض تقرير رصد السوق', 'View Market Scout report'),
                      showLabel: true,
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                            builder: (_) => QuantScoutScreen(
                                  backtest: receipt,
                                  timeline: timeline,
                                  storage: widget.storage,
                                )),
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (!_diagnostics) ...[
            const SizedBox(height: WorkbenchSpace.gap),
            PreviewAction(
              key: const Key('quant-open-advanced-diagnostics'),
              label:
                  l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
              showLabel: true,
              onPressed: () => setState(() => _diagnostics = true),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _diagnosticsSection(
    BuildContext context,
    QuantIntentReceipt? receipt,
    QuantRoleReceipt? timeline,
    Widget Function(String, Object) detail,
    String Function(String) role,
    String Function(String) task,
  ) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return [
      WorkbenchSurface(
          child: Column(
        key: const Key('quant-advanced-diagnostics'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          Text(l('تثبت البصمة سلامة المحتوى، لا هوية المصدر.',
              'A checksum tests integrity, not source identity.')),
          TextField(
            key: const Key('quant-intent-paste'),
            controller: _input,
            enabled: !_busy,
            minLines: 2,
            maxLines: 5,
            maxLength: QuantIntentReceipt.maxBytes,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l('ألصق إيصال JSON', 'Paste JSON receipt'),
            ),
          ),
          OutlinedButton(
            key: const Key('quant-intent-save'),
            onPressed: _busy ? null : _save,
            child: Text(receipt == null
                ? l('تحقق واحفظ على الجهاز', 'Check and save on device')
                : l('تحقق واستبدل الإيصال المحفوظ',
                    'Check and replace saved receipt')),
          ),
          OutlinedButton(
            key: const Key('quant-timeline-save'),
            onPressed: _busy ? null : _saveTimeline,
            child: Text(
                l('تحقق واحفظ سجل الوكلاء', 'Check and save agent timeline')),
          ),
          if (_error != null)
            Text(
                switch (_error) {
                  'invalid' => l('الإيصال غير صالح ولم يُحفظ.',
                      'Invalid receipt. Nothing was saved.'),
                  'read' => l('تعذّرت قراءة الإيصال المحفوظ.',
                      'Unable to read saved receipt.'),
                  _ => l('تعذّر حفظ الإيصال.', 'Unable to save receipt.'),
                },
                key: const Key('quant-intent-error')),
          if (receipt != null) ...[
            detail(l('بصمة التجربة', 'Experiment digest'), receipt.experiment),
            for (final error in receipt.diagnostics)
              detail(l('تشخيص المترجم', 'Compiler diagnostic'),
                  '${error['code']} · ${error['line']}:${error['column']}'),
          ],
          if (timeline != null) ...[
            detail(l('بصمة تجربة السجل', 'Timeline experiment digest'),
                timeline.experiment),
            for (final stage in timeline.stages)
              detail('${role(stage.role)} · ${task(stage.task)}', stage.digest),
          ],
          TextButton(
            onPressed: () => setState(() => _diagnostics = false),
            child: Text(l('أغلق التفاصيل التقنية', 'Close technical details')),
          ),
        ],
      )),
      const SizedBox(height: WorkbenchSpace.gap),
    ];
  }
}
