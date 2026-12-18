import 'dart:async';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import 'preview34_ui.dart';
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
  });

  final List<PineWorkspaceScript> scripts;
  final String symbol, interval;
  final bool Function() current;
  final QuantNativeDiscover discover;
  final QuantNativeSave save;
  final QuantNativeRead read;

  @override
  State<Preview34QuantNativeEntry> createState() => _QuantNativeEntryState();
}

class _QuantNativeEntryState extends State<Preview34QuantNativeEntry> {
  PineWorkspaceScript? _selected;
  PreviewDeepReceipt? _report;
  bool _busy = false;
  String? _status;

  bool get _active => mounted && widget.current();

  Future<void> _execute(PineWorkspaceScript script) async {
    if (!_active || _busy || !identical(script, _selected)) return;
    setState(() {
      _busy = true;
      _status = null;
      _report = null;
    });
    Future<void> writing = Future<void>.value();
    try {
      await showPreviewDeepBacktest(
        context,
        strategyTitle: script.title,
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
          _report = null;
          _status = error is QuantNativeReportCapacity ? 'full' : 'error';
        });
      }
    }
  }

  Future<void> _reopen(PineWorkspaceScript script) async {
    if (!_active || _busy || !identical(script, _selected)) return;
    setState(() {
      _busy = true;
      _report = null;
      _status = 'loading';
    });
    try {
      final result = await widget.read(script);
      if (_active && identical(_selected, script)) {
        setState(() {
          _report = result;
          _status = result == null ? 'empty' : 'saved';
        });
      }
    } on Object {
      if (_active) setState(() => _status = 'error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final strategies = widget.scripts.where(
      (s) => s.kind == PineLaneKind.strategy,
    );
    final selected = _selected;
    final report = _report;
    final broker = report?.broker;
    return Scaffold(
      appBar: AppBar(title: Text(l('اختبار Quant Lab', 'Quant Lab backtest'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.layer,
              border: Border.all(color: palette.line),
              borderRadius: BorderRadius.circular(10),
            ),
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
          if (strategies.isEmpty)
            Text(
              l('احفظ استراتيجية Pine أولًا.', 'Save a Pine strategy first.'),
            ),
          for (final script in strategies)
            OutlinedButton(
              key: ValueKey('quant-native-strategy-${script.id}'),
              onPressed: _busy
                  ? null
                  : () {
                      if (!_active || identical(_selected, script)) return;
                      setState(() => _selected = script);
                      unawaited(_reopen(script));
                    },
              child: Text(
                identical(selected, script)
                    ? '✓ ${script.title}'
                    : script.title,
              ),
            ),
          if (selected != null) ...[
            FilledButton(
              key: const Key('quant-native-run'),
              onPressed: _busy ? null : () => unawaited(_execute(selected)),
              child: Text(
                l('اختبر الاستراتيجية المختارة', 'Backtest selected strategy'),
              ),
            ),
            OutlinedButton(
              key: const Key('quant-native-reopen'),
              onPressed: _busy ? null : () => unawaited(_reopen(selected)),
              child: Text(l('أعد قراءة النتيجة المحفوظة', 'Reload saved result')),
            ),
          ],
          if (_status == 'loading')
            Semantics(
              liveRegion: true,
              child: Text(l('جارٍ قراءة النتيجة المحلية…',
                  'Reading local saved result…')),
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
          if (_status == 'error')
            Text(
              l(
                'تعذّر الوصول إلى النتيجة الموثّقة.',
                'Verified result could not be accessed.',
              ),
            ),
          if (report != null) ...[
            Text(l('النتيجة الموثّقة المحفوظة', 'Saved verified result')),
            Text(
              '${report.window.start.toIso8601String()} → ${report.window.end.toIso8601String()}',
            ),
            Text(
              l('الشموع: ${report.processed}', 'Candles: ${report.processed}'),
            ),
            if (broker != null) ...[
              Text(
                l(
                  'التنفيذات المحاكاة: ${broker.fills}',
                  'Simulated fills: ${broker.fills}',
                ),
              ),
              Text(
                l(
                  'الصفقات المغلقة: ${broker.closedTrades}',
                  'Closed trades: ${broker.closedTrades}',
                ),
              ),
              Text(
                l(
                  'صافي الربح المحاكى: ${broker.netProfit}',
                  'Simulated net profit: ${broker.netProfit}',
                ),
              ),
            ],
            if (report.marketProvenance case final provenance?
                when provenance.valid)
              OutlinedButton(
                key: const Key('quant-native-market-provenance'),
                onPressed: !_active
                    ? null
                    : () => unawaited(
                        showPreviewDeepMarketProvenance(context, provenance),
                      ),
                child: Text(
                  l('بصمات بيانات المحاكاة', 'Simulation data fingerprints'),
                ),
              ),
            if (broker != null && broker.equityCurve.isNotEmpty)
              PreviewDeepEquityCurve(
                key: const Key('quant-native-same-run-curve'),
                points: broker.equityCurve,
              ),
            SelectableText(report.sha256, textDirection: TextDirection.ltr),
          ],
        ],
      ),
    );
  }
}
