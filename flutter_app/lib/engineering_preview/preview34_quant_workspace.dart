import 'dart:async';

import 'package:flutter/material.dart';

import 'ep40_market_intelligence.dart';
import 'preview34_execution_audit.dart';
import 'preview34_ui.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_quant_report_store.dart';
import 'preview34_quant_saved_reports.dart';
import 'preview34_quant_intent_screen.dart';
import 'preview34_quant_launcher.dart';
import 'preview34_quant_model_providers.dart';
import 'preview34_quant_local_research.dart';

export 'preview34_quant_report_store.dart'
    show PreviewQuantWindow, PreviewQuantWindowId;

enum PreviewQuantAdd { added, existing, full, invalid }

/// App-session research shelf. Clearing or exiting the app removes summaries.
class PreviewQuantWorkspace extends ChangeNotifier {
  final reports = PreviewQuantReportStore();
  final _windows = <PreviewQuantWindow>[];
  List<PreviewQuantWindow> get windows => List.unmodifiable(_windows);

  PreviewQuantAdd add(PreviewQuantWindow candidate) {
    if (!candidate.isValid) return PreviewQuantAdd.invalid;
    if (_windows.any((w) => w.id == candidate.id))
      return PreviewQuantAdd.existing;
    if (_windows.length >= 2) return PreviewQuantAdd.full;
    _windows.add(candidate);
    notifyListeners();
    return PreviewQuantAdd.added;
  }

  void remove(PreviewQuantWindowId id) {
    final original = _windows.length;
    _windows.removeWhere((w) => w.id == id);
    if (original != _windows.length) notifyListeners();
  }

  @override
  void dispose() {
    reports.dispose();
    super.dispose();
  }
}

class Preview34QuantWorkspaceScreen extends StatefulWidget {
  const Preview34QuantWorkspaceScreen({
    super.key,
    required this.workspace,
    this.launcher,
    this.researchCurrent,
    this.researchRouteCurrent,
    this.openPaperDesk,
    this.embedded = false,
  });
  final PreviewQuantNativeLauncher? launcher;
  final bool Function() Function()? researchCurrent;
  final bool Function() Function()? researchRouteCurrent;
  final VoidCallback? openPaperDesk;
  final bool embedded;
  final PreviewQuantWorkspace workspace;

  @override
  State<Preview34QuantWorkspaceScreen> createState() =>
      _Preview34QuantWorkspaceScreenState();
}

class _Preview34QuantWorkspaceScreenState
    extends State<Preview34QuantWorkspaceScreen> {
  PreviewQuantWindowId? _selection;
  bool _compare = false;
  bool _diagnosticsOpen = false;
  String? _symbol, _frame;
  bool _opening = false, _openingHistory = false;
  PreviewQuantLaunch? _launchResult, _historyResult;

  Future<void> _launchResearch(PreviewQuantResearchScope scope) async {
    if (_opening || _openingHistory) return;
    final launcher = widget.launcher;
    final current = widget.researchCurrent?.call();
    if (launcher == null || current == null || !current()) return;
    setState(() {
      _opening = true;
      _launchResult = null;
    });
    try {
      final result = await launcher.openResearch(context, scope, current);
      if (mounted && current()) setState(() => _launchResult = result);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openSavedRuns() async {
    if (_opening || _openingHistory) return;
    final launcher = widget.launcher;
    final current = widget.researchCurrent?.call();
    if (launcher == null || current == null || !current()) return;
    setState(() {
      _openingHistory = true;
      _historyResult = null;
    });
    try {
      final result = await launcher.openSavedRuns(context, current);
      if (mounted && current()) setState(() => _historyResult = result);
    } finally {
      if (mounted) setState(() => _openingHistory = false);
    }
  }

  Future<void> _chooseResearchInput({required bool symbol}) async {
    final current = widget.researchCurrent?.call();
    if (_opening || _openingHistory || current?.call() != true) return;
    final title = symbol
        ? previewLabel(context, 'رمز الدراسة', 'Research symbol')
        : previewLabel(context, 'فريم الدراسة', 'Research timeframe');
    final options = symbol
        ? PreviewQuantResearchScope.symbols
        : PreviewQuantResearchScope.intervals;
    final choice = await showPreviewPanel<String>(
      context,
      title,
      Builder(builder: (panel) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in options)
              PreviewAction(
                key: ValueKey('quant-research-option-$option'),
                label: option,
                selected: option == (symbol ? _symbol : _frame),
                showLabel: true,
                onPressed: () => Navigator.of(panel).pop(option),
              ),
          ],
        );
      }),
      fitContent: true,
      waitForDismissal: true,
    );
    if (!mounted || current?.call() != true || choice == null) return;
    setState(() {
      if (symbol) {
        _symbol = choice;
      } else {
        _frame = choice;
      }
      _launchResult = null;
    });
  }

  Widget _researchLaunch(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final symbol = _symbol;
    final frame = _frame;
    final result = _launchResult;
    final p = PreviewPalette.of(context);
    return WorkbenchSurface(
      key: const Key('quant-research-launcher'),
      highlight: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('بحث جديد', 'New research'),
          style: TextStyle(color: p.ink, fontSize: 21, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(l('اختبار استراتيجية Pine محفوظة', 'Backtest a saved Pine strategy'),
          style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(l('المصدر: أرشيف Binance Spot على هذا الجهاز. تُفحص التغطية قبل التشغيل.',
            'Source: Binance Spot archive on this device. Coverage is verified before a run.'),
          style: TextStyle(color: p.muted)),
        const SizedBox(height: 10),
        PreviewRow(
          key: const Key('quant-research-symbol'),
          title: l('الرمز', 'Symbol'),
          subtitle: symbol ?? l('اختر الرمز', 'Select symbol'),
          onTap: _opening || _openingHistory ? null : () => unawaited(_chooseResearchInput(symbol: true)),
        ),
        PreviewRow(
          key: const Key('quant-research-frame'),
          title: l('الفريم', 'Timeframe'),
          subtitle: frame ?? l('اختر الفريم', 'Select timeframe'),
          onTap: _opening || _openingHistory ? null : () => unawaited(_chooseResearchInput(symbol: false)),
        ),
        const SizedBox(height: 8),
        PreviewAction(
          key: const Key('quant-research-choose-strategy'),
          icon: Icons.insights_outlined,
          showLabel: true,
          selected: true,
          size: 48,
          onPressed: _opening || _openingHistory || symbol == null || frame == null ? null :
              () => unawaited(_launchResearch(PreviewQuantResearchScope(symbol, frame))),
          label: _opening ? l('جارٍ فتح الاستراتيجيات…', 'Opening strategies…') :
              l('اختر استراتيجية', 'Choose strategy'),
        ),
        if (result != null && result != PreviewQuantLaunch.opened)
          Semantics(liveRegion: true, child: Text(switch (result) {
            PreviewQuantLaunch.noStrategy => l('احفظ استراتيجية Pine أولًا.', 'Save a Pine strategy first.'),
            PreviewQuantLaunch.busy => l('اختبار محلي آخر مفتوح.', 'Another local backtest is open.'),
            _ => l('محرك البحث المحلي غير متاح لهذه الجلسة.', 'Local research engine unavailable for this session.'),
          }, key: const Key('quant-research-unavailable'))),
      ]),
    );
  }

  PreviewQuantReportResult? _pinResult;
  PreviewQuantWindowId? _pinSubject;

  @override
  void initState() {
    super.initState();
    unawaited(widget.workspace.reports.load());
  }

  Future<void> _pin(PreviewQuantWindow window) async {
    final result = await widget.workspace.reports.pin(window);
    if (!mounted) return;
    setState(() {
      _pinSubject = window.id;
      _pinResult = result;
    });
  }

  Widget _pinAction(BuildContext context, PreviewQuantWindow window) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    final store = widget.workspace.reports;
    final pinned = store.reports.any((r) => r.window.id == window.id);
    final result = _pinSubject == window.id ? _pinResult : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      OutlinedButton(
        key: ValueKey(
            'preview-quant-pin-${window.interval}-${window.firstClose}-${window.lastClose}'),
        onPressed: pinned ||
                store.writing ||
                store.state != PreviewQuantReportState.ready
            ? null
            : () => unawaited(_pin(window)),
        child: Text(pinned
            ? l('محفوظ على الجهاز', 'Saved on this device')
            : l('حفظ التقرير على الجهاز', 'Save report on device')),
      ),
      if (result == PreviewQuantReportResult.full)
        Text(
            l('بلغت حد التقارير المحفوظة. احذف تقريرًا أولًا.',
                'Saved report limit reached. Delete one before saving.'),
            key: const Key('preview-quant-report-limit'),
            style: TextStyle(color: p.muted)),
      if (store.state == PreviewQuantReportState.unavailable ||
          result == PreviewQuantReportResult.unavailable ||
          result == PreviewQuantReportResult.invalid)
        Text(l('لم يتأكد حفظ التقرير.', 'Report save not confirmed.'),
            key: const Key('preview-quant-report-pin-error'),
            style: TextStyle(color: p.muted)),
    ]);
  }

  static String _date(int ms) =>
      '${DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC';
  static String _log(double n) =>
      '${n > 0 ? '+' : ''}${(100 * n).toStringAsFixed(3)}%';

  Widget _window(BuildContext context, PreviewQuantWindow window) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    Widget field(String label, String value, {bool literal = true}) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: p.muted, fontSize: 12)),
              Text(value,
                  textDirection: literal ? TextDirection.ltr : null,
                  style: TextStyle(
                      color: p.ink, fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
        );
    final r = window.correlation;
    return Container(
      key: ValueKey(
          'preview-quant-window-${window.interval}-${window.firstClose}-${window.lastClose}'),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
          color: p.layer,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Binance Spot · ${window.interval}',
            textDirection: TextDirection.ltr,
            style: TextStyle(
                color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
        _pinAction(context, window),
        field(l('نطاق الإغلاقات', 'Closed window'),
            '${_date(window.firstClose)}\n${_date(window.lastClose)}'),
        field(l('أزواج العوائد / الشموع', 'Return pairs / candles'),
            '${window.samples} / ${window.samples + 1}'),
        field('BTCUSDT · ln(Cₙ/C₀)', _log(window.btc)),
        field('ETHUSDT · ln(Cₙ/C₀)', _log(window.eth)),
        field(
            l('ارتباط بيرسون للعوائد', 'Pearson return correlation'),
            r?.toStringAsFixed(4) ??
                l('غير معرّف: التباين صفري', 'Undefined: zero variance'),
            literal: r != null),
        TextButton(
          key: ValueKey(
              'preview-quant-remove-${window.interval}-${window.firstClose}-${window.lastClose}'),
          onPressed: () {
            setState(() {
              if (_selection == window.id) _selection = null;
              _compare = false;
            });
            widget.workspace.remove(window.id);
          },
          child: Text(l('إزالة هذه النافذة', 'Remove this window')),
        ),
      ]),
    );
  }

  Widget _researchOverview(BuildContext context, int windows) {
    final p = PreviewPalette.of(context);
    final store = widget.workspace.reports;
    String l(String ar, String en) => previewLabel(context, ar, en);
    final saved = switch (store.state) {
      PreviewQuantReportState.ready => store.reports.length.toString(),
      PreviewQuantReportState.unavailable => l('غير متاح', 'Unavailable'),
      _ => l('جارٍ التحميل', 'Loading'),
    };
    Widget metric(String label, String value, String key) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: p.muted)),
        Text(value, key: Key(key), style: TextStyle(
          fontSize: 21, fontWeight: FontWeight.w700, color: p.ink)),
      ],
    );
    return WorkbenchSurface(
      key: const Key('preview-quant-overview'),
      highlight: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l('نظرة عامة على البحث', 'Research overview'),
          style: TextStyle(fontSize: 19, color: p.ink,
              fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(spacing: 20, runSpacing: 8, children: [
          metric(l('نوافذ الجلسة', 'Session windows'), '$windows',
              'preview-quant-session-count'),
          metric(l('تقارير السوق المحفوظة', 'Saved market reports'), saved,
              'preview-quant-saved-count'),
        ]),
        const SizedBox(height: 8),
        if (widget.launcher == null)
          Text(l('لتشغيل اختبار Pine محفوظ دون لصق: افتح أدوات الشارت ثم اختبار Quant Lab. يظهر الخيار فقط عند توفر مصدر مؤهل.',
            'To run saved Pine without pasting, open Chart actions, then Quant Lab backtest. The action is shown only with an eligible source.'),
            style: TextStyle(color: p.muted)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Scaffold(
      key: const Key('preview-quant-workspace'),
      backgroundColor: p.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
            title: widget.embedded
                ? l('مكتب الأبحاث الكمية', 'AI Quant Desk')
                : l('مختبر الأبحاث الكمية', 'Quant research lab'),
            actions: [
              const ExecutionAuditButton(),
              if (!widget.embedded) PreviewAction(
                  key: const Key('preview-quant-back'),
                  label: l('رجوع', 'Back'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.pop(context)),
            ]),
        Expanded(
            child: ListenableBuilder(
          listenable:
              Listenable.merge([widget.workspace, widget.workspace.reports]),
          builder: (context, _) {
            final entries = widget.workspace.windows;
            final selected =
                entries.where((w) => w.id == _selection).firstOrNull ??
                    entries.firstOrNull;
            return ListView(
              key: const Key('preview-quant-scroll'),
              padding: const EdgeInsets.all(12),
              children: [
                _researchOverview(context, entries.length),
                const SizedBox(height: 12),
                if (widget.launcher != null && widget.researchCurrent != null) ...[
                  _researchLaunch(context),
                  const SizedBox(height: 12),
                ],
                if (Preview34QuantLocalResearch.available) ...[
                  WorkbenchSurface(
                    child: PreviewRow(
                      key: const Key('quant-open-local-agent-research'),
                      title: l('مختبر الوكلاء والأرشيف', 'Agent lab & archive'),
                      subtitle: l('تغطية البيانات، الاستراتيجيات، الجلسات والتقارير المحفوظة.',
                          'Data coverage, strategies, sessions and saved reports.'),
                      onTap: () {
                        final capture = widget.researchCurrent;
                        final current =
                            (widget.researchRouteCurrent ?? capture)?.call();
                        if (current == null || !current()) return;
                        unawaited(Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) =>
                            Preview34QuantLocalResearch(
                              current: current,
                              captureOperation: capture,
                            )),
                        ));
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.launcher?.hasSavedRuns == true) ...[
                  const SizedBox(height: 10),
                  WorkbenchSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PreviewAction(
                          key: const Key('quant-research-saved-pine'),
                          icon: Icons.folder_open_outlined,
                          showLabel: true,
                          size: 48,
                          label: _openingHistory
                              ? l('جارٍ قراءة الاختبارات المحفوظة…', 'Reading saved backtests…')
                              : l('اختبارات Pine المحفوظة', 'Saved Pine backtests'),
                          onPressed: _opening || _openingHistory
                              ? null : () => unawaited(_openSavedRuns()),
                        ),
                        if (_historyResult case final result?
                            when result != PreviewQuantLaunch.opened)
                          Semantics(
                            liveRegion: true,
                            child: Text(l('تعذّر فتح الاختبارات المحفوظة.',
                              'Saved Pine backtests could not be opened.'),
                              key: const Key('quant-research-saved-pine-unavailable')),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.openPaperDesk != null) ...[
                  WorkbenchSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PreviewHeading(
                          title: l('التداول الافتراضي', 'Paper Trading'),
                          subtitle: l(
                            'راجع السعر والمخاطر، ثم أكّد بنفسك. يبقى كل شيء في الدفتر المحلي.',
                            'Review the quote and risk, then confirm yourself. Everything stays in the local journal.'),
                        ),
                        const SizedBox(height: 8),
                        PreviewAction(
                          key: const Key('quant-open-paper-desk'),
                          icon: Icons.fact_check_outlined,
                          label: l('افتح مكتب التنفيذ الافتراضي', 'Open Paper Execution Desk'),
                          showLabel: true,
                          onPressed: widget.openPaperDesk,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                WorkbenchSurface(
                  child: PreviewRow(
                    key: const Key('quant-model-providers'),
                    title: l('مزودو النماذج', 'Model providers'),
                    subtitle: l('تحقق من التوفر دون تشغيل نموذج أو تكاليف.',
                        'Check availability without inference or charges.'),
                    trailing: const Icon(Icons.hub_outlined),
                    onTap: () => unawaited(Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const Preview34QuantModelProviderScreen(),
                      ),
                    )),
                  ),
                ),
                const SizedBox(height: 12),
                WorkbenchSurface(
                  child: PreviewRow(
                    key: const Key('quant-market-intelligence'),
                    title: l('معلومات السوق', 'Market intelligence'),
                    subtitle: l('استعرض لقطات Polymarket وHyperliquid المحفوظة.',
                        'Review saved Polymarket and Hyperliquid snapshots.'),
                    trailing: const Icon(Icons.manage_search_outlined),
                    onTap: () {
                      final current = (widget.researchRouteCurrent ?? widget.researchCurrent)?.call();
                      if (current != null && !current()) return;
                      unawaited(Navigator.of(context).push<void>(
                        MaterialPageRoute(builder: (_) => Ep40MarketIntelligence(current: current)),
                      ));
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Text(l('سجل أبحاث هذه الجلسة', 'Research in this session'),
                    style: TextStyle(
                        color: p.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                    l('أضف نافذتين كحد أقصى من بحث مقارنة الأسواق. لا تنزيل جديد ولا توقعات.',
                        'Add up to two verified windows from Market comparison research. No new downloads or forecasts.'),
                    style: TextStyle(color: p.muted)),
                const SizedBox(height: 12),
                TextButton(
                  key: const Key('preview-quant-open-saved'),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => Preview34QuantSavedReports(
                              reports: widget.workspace.reports,
                            )),
                  ),
                  child: Text(l('التقارير المحفوظة على الجهاز',
                      'Saved reports on this device')),
                ),
                PreviewAction(
                  key: const Key('preview-quant-open-dashboard'),
                  label: l('لوحة البحث والوكلاء', 'Research and agent dashboard'),
                  showLabel: true,
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => const Preview34QuantIntentScreen()),
                  ),
                ),
                PreviewAction(
                  key: const Key('preview-quant-diagnostics'),
                  onPressed: () => setState(
                      () => _diagnosticsOpen = !_diagnosticsOpen),
                  icon: _diagnosticsOpen ? Icons.expand_more : Icons.chevron_right,
                  selected: _diagnosticsOpen,
                  showLabel: true,
                  label: l('التشخيص المتقدم والتدقيق',
                      'Advanced Diagnostics & Audit'),
                ),
                if (_diagnosticsOpen)
                TextButton(
                  key: const Key('preview-quant-open-intent-receipt'),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const Preview34QuantIntentScreen(
                        diagnosticsInitiallyOpen: true)),
                  ),
                  child: Text(l('إيصال الاختبار البحثي', 'Research backtest receipt')),
                ),
                if (selected == null)
                  Text(l('لم تُضف نوافذ بعد.', 'No windows added yet.'),
                      key: const Key('preview-quant-empty'),
                      style: TextStyle(color: p.ink))
                else ...[
                  if (entries.length == 2) ...[
                    LayoutBuilder(builder: (context, bounds) {
                      final controls = <Widget>[
                        for (final (index, window) in entries.indexed)
                          PreviewAction(
                            key: ValueKey('preview-quant-select-$index'),
                            label:
                                l('نافذة ${index + 1}', 'Window ${index + 1}'),
                            showLabel: true,
                            selected: !_compare && selected.id == window.id,
                            onPressed: () => setState(() {
                              _selection = window.id;
                              _compare = false;
                            }),
                          ),
                      ];
                      if (bounds.maxWidth < 250)
                        return Column(children: controls);
                      return Row(children: [
                        Expanded(child: controls.first),
                        const SizedBox(width: 6),
                        Expanded(child: controls.last),
                      ]);
                    }),
                    OutlinedButton(
                      key: const Key('preview-quant-compare'),
                      onPressed: () => setState(() => _compare = !_compare),
                      child: Text(_compare
                          ? l('عرض نافذة واحدة', 'Show one window')
                          : l('عرض النافذتين', 'Show both windows')),
                    ),
                    const SizedBox(height: 5),
                  ],
                  if (_compare && entries.length == 2)
                    LayoutBuilder(builder: (context, constraints) {
                      final cards = [
                        for (final window in entries) _window(context, window)
                      ];
                      if (constraints.maxWidth < 560) {
                        return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: cards);
                      }
                      return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: cards.first),
                            const SizedBox(width: 10),
                            Expanded(child: cards.last),
                          ]);
                    })
                  else
                    _window(context, selected),
                ],
              ],
            );
          },
        )),
      ])),
    );
  }
}
