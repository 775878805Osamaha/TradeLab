import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_ui.dart';
import 'preview34_quant_agent_run.dart';
import 'preview34_quant_native_report_store.dart';
import 'preview_deep_backtest.dart';

typedef QuantNativeDiscover = Future<PreviewDeepDriver?> Function(
  PineWorkspaceScript,
  PreviewDeepCancellation,
);
typedef QuantNativeSave = Future<void> Function(
  PineWorkspaceScript,
  PreviewDeepReceipt,
);
typedef QuantNativeRead = Future<PreviewDeepReceipt?> Function(
  PineWorkspaceScript,
);

/// Research on the chart's admitted native archive. Audit imports are separate.
class Preview34QuantNativeEntry extends StatefulWidget {
  const Preview34QuantNativeEntry({
    super.key,
    required this.scripts,
    required this.symbol,
    required this.interval,
    required this.current,
    required this.discover,
    required this.save,
    required this.read,
    this.retirement,
  });

  final List<PineWorkspaceScript> scripts;
  final String symbol, interval;
  final bool Function() current;
  final QuantNativeDiscover discover;
  final QuantNativeSave save;
  final QuantNativeRead read;
  final ValueNotifier<bool>? retirement;

  @override
  State<Preview34QuantNativeEntry> createState() => _QuantNativeEntryState();
}

class _QuantNativeEntryState extends State<Preview34QuantNativeEntry> {
  PineWorkspaceScript? _selected;
  PreviewDeepReceipt? _report;
  bool _busy = false;
  String? _status;
  String? _reloadNotice;

  bool get _active => mounted && widget.retirement?.value != true &&
      widget.current();

  @override
  void initState() {
    super.initState();
    widget.retirement?.addListener(_retired);
  }

  @override
  void dispose() {
    widget.retirement?.removeListener(_retired);
    super.dispose();
  }

  void _retired() {
    if (mounted) setState(() {});
  }

  Future<void> _execute(PineWorkspaceScript script) async {
    if (!_active || _busy || !identical(script, _selected)) return;
    setState(() {
      _busy = true;
      _status = null;
      _reloadNotice = null;
      _report = null;
    });
    Future<void> writing = Future<void>.value();
    try {
      await showPreviewDeepBacktest(
        context,
        strategyTitle: script.title,
        retirement: widget.retirement,
        discoverDriver: (token) async {
          if (!_active || !identical(_selected, script)) return null;
          final driver = await widget.discover(script, token);
          return _active && !token.requested ? driver : null;
        },
        onVerified: (receipt) {
          if (_active && identical(_selected, script)) {
            // Keep at most the latest completed run. Attach the error handler
            // immediately, even while the backtest page remains open.
            writing = writing.then((_) async {
              if (_active && identical(_selected, script)) {
                await _persist(script, receipt);
              }
            });
          }
        },
      );
      await writing;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _persist(
    PineWorkspaceScript script,
    PreviewDeepReceipt receipt,
  ) async {
    try {
      await widget.save(script, receipt);
      if (_active && identical(_selected, script)) {
        setState(() {
          _report = receipt;
          _status = 'saved';
        });
      }
    } on Object catch (error) {
      if (_active && identical(_selected, script)) {
        setState(() {
          _report = receipt;
          _status = error is QuantNativeReportCapacity ? 'full' : 'unsaved';
        });
      }
    }
  }

  Future<void> _reopen(PineWorkspaceScript script) async {
    if (!_active || _busy || !identical(script, _selected)) return;
    final retain = _report != null;
    setState(() {
      _busy = true;
      _reloadNotice = 'loading';
    });
    try {
      final result = await widget.read(script);
      if (_active && identical(_selected, script)) {
        setState(() {
          if (result != null) {
            _report = result;
            _status = 'saved';
          } else if (!retain) {
            _status = 'empty';
          }
          _reloadNotice = retain && result == null ? 'missing' : null;
        });
      }
    } on Object {
      if (_active && identical(_selected, script)) setState(() {
        if (!retain) _status = 'error';
        _reloadNotice = retain ? 'failed' : null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSavedAudit(PreviewDeepReceipt report) async {
    if (!_active || !identical(report, _report) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    final s = _selected;
    String l(String ar, String en) => previewLabel(context, ar, en);
    final provenance = report.marketProvenance;
    final saved = _status == 'saved';
    await showPreviewPanel<void>(
      context,
      l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
      Builder(builder: (context) {
        if (!_active || !identical(report, _report) ||
            !identical(s, _selected)) return const SizedBox.shrink();
        Widget field(String label, String digest) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              SelectableText(digest, textDirection: TextDirection.ltr),
            ],
          ),
        );
        return Column(
          key: const Key('quant-native-advanced-audit'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(saved
              ? l('البصمات تخص هذا التشغيل المحفوظ فقط.',
                  'These fingerprints belong to this saved run only.')
              : l('البصمات تخص نتيجة التشغيل الحالية غير المحفوظة.',
                  'These fingerprints belong to the current unsaved run.')),
            const SizedBox(height: 8),
            field(l('بصمة التقرير', 'Report fingerprint'), report.sha256),
            if (provenance != null && provenance.valid) ...[
              field(l('بصمة الأرشيف', 'Archive fingerprint'), provenance.archiveSha256),
              field(l('بصمة بيانات السوق', 'Market data fingerprint'), provenance.marketSha256),
            ],
          ],
        );
      }),
      fitContent: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final strategies = widget.scripts.where(
      (s) => s.kind == PineLaneKind.strategy,
    );
    final selected = _selected;
    final report = _active ? _report : null;
    final broker = report?.broker;
    Widget metric(String text) => DecoratedBox(
      decoration: BoxDecoration(
        color: palette.layer,
        border: Border.all(color: palette.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        child: Column(children: [
          PreviewChromeBar(
            title: l('اختبار استراتيجية Pine', 'Pine strategy backtest'),
            actions: [
              PreviewAction(
                key: const Key('quant-native-back'),
                label: l('رجوع', 'Back'),
                icon: Icons.arrow_back,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Expanded(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          WorkbenchSurface(
            highlight: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l('نطاق البحث المحلي', 'Local research scope')),
                const SizedBox(height: 4),
                Text('${widget.symbol} · ${widget.interval}',
                  key: const Key('quant-native-research-scope'),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l(
              'محاكاة من الأرشيف المؤهّل فقط. ليست تحققًا مستقلًا ولا تسمح بالتداول.',
              'Simulation from the admitted archive only. Not independent validation or trading authority.',
            ),
          ),
          const SizedBox(height: 16),
          if (!_active)
            Text(l('انتهت جلسة البحث. ارجع وافتح اختبارًا جديدًا.',
                'Research session ended. Go back and open a new backtest.'),
                key: const Key('quant-native-session-ended')),
          if (strategies.isEmpty)
            Text(
              l('احفظ استراتيجية Pine أولًا.', 'Save a Pine strategy first.'),
            ),
          for (final script in strategies)
            Semantics(
              key: ValueKey('quant-native-strategy-state-${script.id}'),
              selected: identical(selected, script),
              child: PreviewAction(
                key: ValueKey('quant-native-strategy-${script.id}'),
                onPressed: _busy || !_active
                    ? null
                    : () {
                        if (!_active || identical(_selected, script)) return;
                        setState(() {
                          _selected = script;
                          _report = null;
                          _status = null;
                          _reloadNotice = null;
                        });
                        unawaited(_reopen(script));
                      },
                showLabel: true,
                selected: identical(selected, script),
                icon: identical(selected, script) ? Icons.check : Icons.code,
                label: script.title,
                size: 48,
              ),
            ),
          if (selected != null) ...[
            PreviewAction(
              key: const Key('quant-native-run'),
              showLabel: true,
              selected: true,
              size: 48,
              icon: Icons.play_arrow,
              onPressed: _busy || !_active ? null : () => unawaited(_execute(selected)),
              label: l('اختبر الاستراتيجية المختارة', 'Backtest selected strategy'),
            ),
            PreviewAction(
              key: const Key('quant-native-reopen'),
              showLabel: true,
              size: 48,
              icon: Icons.folder_open_outlined,
              onPressed: _busy || !_active ? null : () => unawaited(_reopen(selected)),
              label: l('أعد قراءة النتيجة المحفوظة', 'Reload saved result'),
            ),
          ],
          if (_reloadNotice == 'loading')
            Semantics(
              liveRegion: true,
              child: Text(l('جارٍ قراءة النتيجة المحلية…',
                  'Reading local saved result…')),
            ),
          if (_reloadNotice == 'failed' || _reloadNotice == 'missing')
            Semantics(
              liveRegion: true,
              child: Text(
                _reloadNotice == 'failed'
                  ? l('تعذّر إعادة القراءة. بقيت النتيجة المعروضة دون تغيير.',
                      'Reload failed. The displayed result was kept.')
                  : l('لم توجد نتيجة محفوظة. بقيت النتيجة المعروضة دون تغيير.',
                      'No saved result was found. The displayed result was kept.'),
                key: const Key('quant-native-reload-notice'),
              ),
            ),
          if (_status == 'empty')
            Text(
              l(
                'لا توجد نتيجة لهذا النطاق وإصدار الاستراتيجية.',
                'No saved result for this scope and strategy revision.',
              ),
            ),
          if (_status == 'full')
            Text(l(
              'امتلأت النتائج المحلية. بقيت التقارير السابقة دون تغيير.',
              'Local report storage is full. All prior reports were kept.',
            )),
          if (_status == 'unsaved')
            Text(l('تعذّر حفظ النتيجة. تبقى معروضة في هذه الجلسة فقط.',
                'Could not save the result. It is visible in this session only.')),
          if (_status == 'error')
            Text(
              l(
                'تعذّر الوصول إلى النتيجة الموثّقة.',
                'Verified result could not be accessed.',
              ),
            ),
          if (report != null) ...[
            const SizedBox(height: WorkbenchSpace.gap),
            WorkbenchSurface(
              key: const Key('quant-native-result-summary'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PreviewHeading(title: _status == 'saved'
                    ? l('النتيجة الموثّقة المحفوظة', 'Saved verified result')
                    : l('نتيجة التشغيل الحالية · غير محفوظة', 'Current run · not saved')),
                  const SizedBox(height: 7),
                  Text(l('البداية (UTC)', 'Start (UTC)'),
                    style: TextStyle(fontSize: 11, color: palette.muted)),
                  WorkbenchUtcStamp(report.window.start.toUtc().toIso8601String(),
                    key: const Key('quant-native-window-start'),
                    style: TextStyle(fontSize: 11, color: palette.muted)),
                  const SizedBox(height: 5),
                  Text(l('النهاية (UTC)', 'End (UTC)'),
                    style: TextStyle(fontSize: 11, color: palette.muted)),
                  WorkbenchUtcStamp(report.window.end.toUtc().toIso8601String(),
                    key: const Key('quant-native-window-end'),
                    style: TextStyle(fontSize: 11, color: palette.muted)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    metric(l('الشموع: ${report.processed}', 'Candles: ${report.processed}')),
                    if (broker != null) ...[
                      metric(l('التنفيذات المحاكاة: ${broker.fills}',
                          'Simulated fills: ${broker.fills}')),
                      metric(l('الصفقات المغلقة: ${broker.closedTrades}',
                          'Closed trades: ${broker.closedTrades}')),
                      metric(l('صافي الربح المحاكى: ${broker.netProfit}',
                          'Simulated net profit: ${broker.netProfit}')),
                    ],
                  ]),
                ],
              ),
            ),
            const SizedBox(height: WorkbenchSpace.gap),
            if (broker != null && broker.equityCurve.isNotEmpty)
              PreviewDeepEquityCurve(
                key: const Key('quant-native-same-run-curve'),
                points: broker.equityCurve,
              ),
            if (_status == 'saved' && selected != null &&
                report.marketProvenance?.valid == true)
              PreviewAction(
                key: const Key('quant-native-open-agent-run'),
                label: l('بحث الوكلاء على هذا النطاق', 'Agent research for this range'),
                icon: Icons.groups_outlined,
                showLabel: true,
                onPressed: !_active || _busy ? null : () {
                  bool owns() => _active && identical(_selected, selected) &&
                      identical(_report, report);
                  unawaited(Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => Preview34QuantAgentRun(
                      script: selected, window: report.window,
                      archiveHash: report.marketProvenance!.archiveSha256, symbol: widget.symbol,
                      interval: widget.interval, current: owns,
                    ),
                  )));
                },
              ),
            PreviewAction(
              key: const Key('quant-native-market-provenance'),
              label: l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
              showLabel: true,
              onPressed: !_active || _busy
                  ? null
                  : () => unawaited(_openSavedAudit(report)),
            ),
          ],
        ],
          )),
        ]),
      ),
    );
  }
}
