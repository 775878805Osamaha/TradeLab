import '../data/secure_record_queue.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ep40_research_boundary.dart';
import 'preview34_quant_intent_receipt.dart';
import 'preview34_ui.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_quant_risk_receipt.dart';
import 'preview34_quant_risk_screen.dart';
import 'preview34_quant_scout_screen.dart';
import 'preview34_quant_forward_receipt.dart';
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

enum _SavedEvidenceState { loading, missing, unavailable, available }

typedef _SavedEvidence<T> = ({_SavedEvidenceState state, T? receipt});

class _IntentState extends State<Preview34QuantIntentScreen> {
  final _input = TextEditingController();
  QuantIntentReceipt? _receipt;
  QuantRoleReceipt? _timeline;
  _SavedEvidence<QuantRiskReceipt> _risk =
      (state: _SavedEvidenceState.missing, receipt: null);
  _SavedEvidence<QuantForwardReceipt> _forward =
      (state: _SavedEvidenceState.missing, receipt: null);
  var _evidenceGeneration = 0;
  final _loaded = <String, String?>{};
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
    if (!_busy) setState(() { _busy = true; _error = null; });
    _evidenceGeneration++;
    _receipt = null;
    _timeline = null;
    _loaded.clear();
    QuantRoleReceipt? timeline;
    var timelineReadError = false;
    try {
      final text = await widget.storage.read(
        key: Preview34QuantIntentScreen.timelineKey,
      );
      timeline = text == null ? null : QuantRoleReceipt.parse(text);
      _loaded[Preview34QuantIntentScreen.timelineKey] = text;
    } on Object {
      timelineReadError = true;
    }
    try {
      final text = await widget.storage.read(
        key: Preview34QuantIntentScreen.storageKey,
      );
      final receipt = text == null ? null : QuantIntentReceipt.parse(text);
      _loaded[Preview34QuantIntentScreen.storageKey] = text;
      if (!mounted) return;
      setState(() {
        _receipt = receipt;
        _timeline = timeline;
        if (timelineReadError) _error = 'read';
        _busy = false;
      });
      if (receipt != null) unawaited(_refreshEvidence(receipt));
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
    const key = Preview34QuantIntentScreen.storageKey;
    if (_busy || !_loaded.containsKey(key)) return;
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
      try {
        await SecureRecordQueue.replace(widget.storage, key, _loaded[key],
            receipt.envelope, () => mounted);
        _loaded[key] = receipt.envelope;
      } on Object {
        _loaded.remove(key);
        rethrow;
      }
      if (!mounted) return;
      _input.clear();
      setState(() {
        _receipt = receipt;
        _busy = false;
      });
      unawaited(_refreshEvidence(receipt));
    } on Object {
      if (mounted)
        setState(() {
          _error = 'write';
          _busy = false;
        });
    }
  }

  Future<void> _saveTimeline() async {
    const key = Preview34QuantIntentScreen.timelineKey;
    if (_busy || !_loaded.containsKey(key)) return;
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
      try {
        await SecureRecordQueue.replace(widget.storage, key, _loaded[key],
            timeline.envelope, () => mounted);
        _loaded[key] = timeline.envelope;
      } on Object {
        _loaded.remove(key);
        rethrow;
      }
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

  Future<_SavedEvidence<T>> _readEvidence<T>(
    String key,
    T Function(String) parse,
  ) async {
    try {
      final raw = await widget.storage.read(key: key);
      if (raw == null) {
        return (state: _SavedEvidenceState.missing, receipt: null);
      }
      return (state: _SavedEvidenceState.available, receipt: parse(raw));
    } on Object {
      return (state: _SavedEvidenceState.unavailable, receipt: null);
    }
  }

  Future<void> _refreshEvidence(QuantIntentReceipt receipt) async {
    final generation = ++_evidenceGeneration;
    setState(() {
      _risk = (state: _SavedEvidenceState.loading, receipt: null);
      _forward = (state: _SavedEvidenceState.loading, receipt: null);
    });
    final risk = _readEvidence(QuantRiskScreen.storageKey,
        (raw) => QuantRiskReceipt.parse(raw, receipt));
    final forward = receipt.status == 'BACKTESTED'
        ? await _readEvidence(QuantForwardScreen.storageKey,
            (raw) => QuantForwardReceipt.parse(raw, receipt))
        : (state: _SavedEvidenceState.missing, receipt: null);
    final riskResult = await risk;
    if (!mounted ||
        generation != _evidenceGeneration ||
        !identical(_receipt, receipt)) {
      return;
    }
    setState(() {
      _risk = riskResult;
      _forward = forward;
    });
  }

  Future<Ep40ResearchBoundary> _boundary(
      QuantIntentReceipt intent, QuantRoleReceipt timeline) async {
    final stamp = _evidenceGeneration;
    const keys = [
      Preview34QuantIntentScreen.storageKey, Preview34QuantIntentScreen.timelineKey,
      QuantScoutScreen.storageKey, QuantForwardScreen.storageKey, QuantRiskScreen.storageKey,
    ];
    final records = <String, String?>{};
    for (final key in keys) {
      records[key] = await widget.storage.read(key: key);
    }
    // Treat a changed pointer or stale dashboard as unavailable. Never overwrite
    // or synthesize missing evidence, even if the experiment IDs still match.
    for (final key in keys.reversed) {
      if (records[key] != await widget.storage.read(key: key)) {
        throw const FormatException('Changed evidence');
      }
    }
    if (!mounted || _busy || stamp != _evidenceGeneration ||
        !identical(_receipt, intent) || !identical(_timeline, timeline) ||
        records[keys[0]] != intent.envelope || records[keys[1]] != timeline.envelope) {
      throw const FormatException('Changed experiment');
    }
    return Ep40ResearchBoundary.check(intent, timeline,
        records[keys[2]]!, records[keys[3]]!, records[keys[4]]);
  }

  Future<void> _openEvidence(
    QuantIntentReceipt receipt,
    Widget destination,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => destination),
    );
    if (mounted && identical(_receipt, receipt)) {
      await _refreshEvidence(receipt);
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
        automaticallyImplyLeading: false,
        leading: Navigator.canPop(context)
            ? const WorkbenchBackButton(key: Key('quant-dashboard-back'))
            : null,
        backgroundColor: palette.surface,
        actions: [
          if (receipt != null && receipt.status == 'BACKTESTED')
            IconButton(
              key: const Key('quant-forward-open'),
              tooltip: l('تشخيص التطوير على نافذة لاحقة',
                  'Forward development diagnostic'),
              icon: TradeVectorIcon(TradeGlyph.research, color: scheme.primary),
              onPressed: () => _openEvidence(
                receipt,
                QuantForwardScreen(backtest: receipt, storage: widget.storage),
              ),
            ),
          if (receipt != null)
            IconButton(
              key: const Key('quant-risk-open'),
              tooltip: l('مراجعة المخاطر البحثية', 'Research risk review'),
              icon: TradeVectorIcon(TradeGlyph.shield, color: scheme.primary),
              onPressed: () => _openEvidence(
                receipt,
                QuantRiskScreen(backtest: receipt, storage: widget.storage),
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
          if (receipt != null) ...[
            const SizedBox(height: WorkbenchSpace.gap),
            _savedDecisionSurface(context, receipt),
          ],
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
                  if (!_busy && timeline?.state == 'complete')
                    Ep40BoundaryButton(
                      key: ValueKey((_evidenceGeneration, timeline)),
                      arabic: Localizations.localeOf(context).languageCode == 'ar',
                      read: () => _boundary(receipt, timeline!),
                    ),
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

  Widget _savedDecisionSurface(
    BuildContext context,
    QuantIntentReceipt parent,
  ) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final risk = _risk.receipt;
    final forward = _forward.receipt;
    String status(_SavedEvidenceState state, String available) =>
        switch (state) {
          _SavedEvidenceState.loading =>
            l('جارٍ التحقق من التطابق…', 'Checking the saved match…'),
          _SavedEvidenceState.missing =>
            l('لا يوجد تقرير محفوظ.', 'No saved report.'),
          _SavedEvidenceState.unavailable => l(
              'التقرير المحفوظ غير متاح لهذا الاختبار.',
              'The saved report is unavailable for this backtest.',
            ),
          _SavedEvidenceState.available => available,
        };
    Widget row(
        {required String id,
        required String title,
        required TradeGlyph icon,
        required String summary,
        required VoidCallback open}) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              key: ValueKey('quant-saved-decision-$id'),
              label: Text(title),
              icon: TradeVectorIcon(icon,
                  color: Theme.of(context).colorScheme.primary),
              style: TextButton.styleFrom(
                padding: const EdgeInsetsDirectional.only(end: 8),
                minimumSize: const Size(0, WorkbenchSpace.target),
                alignment: AlignmentDirectional.centerStart,
              ),
              onPressed: open,
            ),
            Semantics(
              liveRegion: true,
              child: Text(summary,
                  key: ValueKey('quant-saved-decision-$id-state'),
                  style: TextStyle(color: p.muted)),
            ),
          ],
        ),
      );
    }

    final riskSummary = risk?.closedTrades == null
        ? l('لا اعتماد: لا يوجد اختبار مكتمل.',
            'Not approved: no completed backtest.')
        : risk!.reasons.contains('insufficient_trades')
            ? l('لا اعتماد: ${risk.closedTrades} صفقة مغلقة مقابل حد أدنى ${risk.minimumTrades}.',
                'Not approved: ${risk.closedTrades} closed trades; minimum ${risk.minimumTrades}.')
            : l('لا اعتماد: لم يُجرَ تحقق مستقل.',
                'Not approved: independent validation was not performed.');
    final forwardBars = forward?.bars;
    final forwardCloses = forward?.closed;
    final forwardSummary = forwardBars == null || forwardCloses == null
        ? l('لم يجتز تشخيص نافذة التطوير اللاحقة.',
            'The later development window was not accepted.')
        : l('$forwardBars شمعة · $forwardCloses صفقة مغلقة · تشخيص تطوير فقط.',
            '$forwardBars bars · $forwardCloses closed trades · development only.');
    return WorkbenchSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l('قرارات وتقارير محفوظة', 'Saved decisions and reports'),
              key: const Key('quant-saved-decisions'),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
              l('هذه التقارير لا تعني تشغيل أدوار إضافية أو منح إذن تداول.',
                  'These reports do not indicate more roles ran or grant trading permission.'),
              style: TextStyle(color: p.muted)),
          row(
            id: 'risk',
            title: l('مراجعة المخاطر', 'Risk review'),
            icon: TradeGlyph.shield,
            summary: status(_risk.state, riskSummary),
            open: () => _openEvidence(parent,
                QuantRiskScreen(backtest: parent, storage: widget.storage)),
          ),
          if (parent.status == 'BACKTESTED')
            row(
              id: 'forward',
              title: l('تشخيص نافذة لاحقة', 'Later-window diagnostic'),
              icon: TradeGlyph.research,
              summary: status(_forward.state, forwardSummary),
              open: () => _openEvidence(
                  parent,
                  QuantForwardScreen(
                      backtest: parent, storage: widget.storage)),
            ),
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
            onPressed: _busy || !_loaded.containsKey(Preview34QuantIntentScreen.storageKey) ? null : _save,
            child: Text(receipt == null
                ? l('تحقق واحفظ على الجهاز', 'Check and save on device')
                : l('تحقق واستبدل الإيصال المحفوظ',
                    'Check and replace saved receipt')),
          ),
          OutlinedButton(
            key: const Key('quant-timeline-save'),
            onPressed: _busy || !_loaded.containsKey(Preview34QuantIntentScreen.timelineKey) ? null : _saveTimeline,
            child: Text(
                l('تحقق واحفظ سجل الوكلاء', 'Check and save agent timeline')),
          ),
          if (!_busy && _loaded.length < 2)
            OutlinedButton(
              key: const Key('quant-intent-retry-read'),
              onPressed: _load,
              child: Text(l('إعادة قراءة السجلات', 'Retry reading records')),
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
