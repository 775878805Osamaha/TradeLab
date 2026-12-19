import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_closed_candles.dart';
import 'preview34_quant_agent_run.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_ui.dart';
import 'preview_deep_backtest.dart';

/// Desktop qualification on the same Quant Desk, not a standalone app.
/// The fixed workspace and archive configuration are supplied by the
/// owner/runner; neither can be entered or overwritten from this screen.
class Preview34QuantLocalResearch extends StatefulWidget {
  const Preview34QuantLocalResearch({super.key, required this.current});

  final bool Function() current;
  static const _workspace =
      String.fromEnvironment('TRADELAB_RESEARCH_PINE_WORKSPACE');
  static bool get available =>
      PreviewQuantResearchTransport.enabled && _workspace.startsWith('/');

  @override
  State<Preview34QuantLocalResearch> createState() => _LocalResearchState();
}

class _LocalResearchState extends State<Preview34QuantLocalResearch> {
  final _start = TextEditingController(), _end = TextEditingController();
  List<PineWorkspaceScript> _strategies = const [];
  PineWorkspaceScript? _strategy;
  _Archive? _archive;
  bool _loading = false, _problem = false;
  bool get _active => mounted && widget.current();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_active || _loading || !Preview34QuantLocalResearch.available) return;
    setState(() {
      _loading = true;
      _problem = false;
    });
    try {
      final store =
          PineWorkspaceStore(File(Preview34QuantLocalResearch._workspace));
      final workspace = await store.load();
      if (!_active) return;
      final worker = await PreviewQuantResearchTransport.launch();
      try {
        final catalog = await worker.request('catalog');
        final archive = _Archive.decode(catalog);
        if (!_active) return;
        setState(() {
          _strategy = null;
          _strategies = workspace.scripts
              .where((script) =>
                  script.kind == PineLaneKind.strategy && script.inputs.isEmpty)
              .toList();
          _archive = archive;
          final back = archive.end
              .subtract(Duration(milliseconds: 2400 * archive.frame));
          _start.text =
              _utc(back.isAfter(archive.start) ? back : archive.start);
          _end.text = _utc(archive.end);
        });
      } finally {
        await worker.close();
      }
    } on Object {
      if (_active) setState(() => _problem = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _utc(DateTime dt) =>
      dt.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

  PreviewDeepWindow? _range(_Archive archive) {
    final start = previewDeepUtcMinute(_start.text);
    final end = previewDeepUtcMinute(_end.text);
    if (start == null ||
        end == null ||
        !start.isBefore(end) ||
        start.isBefore(archive.start) ||
        end.isAfter(archive.end) ||
        start.millisecondsSinceEpoch % archive.frame != 0 ||
        end.millisecondsSinceEpoch % archive.frame != 0) return null;
    final count = end.difference(start).inMilliseconds ~/ archive.frame;
    return count >= 400 && count <= 2400 ? (start: start, end: end) : null;
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final archive = _archive;
    final strategy = _strategy;
    final range = archive == null ? null : _range(archive);
    Widget time(String key, String label, TextEditingController controller) =>
        TextField(
            key: Key(key),
            controller: controller,
            keyboardType: TextInputType.datetime,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: label),
            onChanged: (_) => setState(() {}));
    return Scaffold(
        backgroundColor: palette.surface,
        body: SafeArea(
            child: Column(
          children: [
            PreviewChromeBar(
                title: l('مختبر البحث المحلي', 'Local research lab'),
                actions: [
                  PreviewAction(
                      label: l('رجوع', 'Back'),
                      icon: Icons.arrow_back,
                      onPressed: () => Navigator.pop(context))
                ]),
            Expanded(
                child: ListView(
              key: const Key('quant-app-research-setup'),
              padding: const EdgeInsets.all(16),
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_problem) ...[
                  Text(l('تعذّر فتح الأرشيف المؤهّل أو مكتبة Pine المحلية.',
                      'Could not open the admitted archive or the local Pine library.')),
                  PreviewAction(
                      label: l('أعد المحاولة', 'Retry'),
                      showLabel: true,
                      onPressed: _loading ? null : () => unawaited(_load())),
                ],
                if (archive != null && !_problem) ...[
                  WorkbenchSurface(
                      highlight: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PreviewHeading(
                              title: l('السوق والأرشيف', 'Market and archive'),
                              subtitle:
                                  '${archive.symbol} · ${archive.interval} · Binance Spot'),
                          Text(archive.synthetic
                              ? l('بيانات اختبار اصطناعية',
                                  'Synthetic test data')
                              : l('أرشيف مغلق ثبّته المضيف؛ لا أسعار مباشرة.',
                                  'Host-pinned closed archive; not live quotes.')),
                          time('quant-local-from', l('من UTC', 'From UTC'),
                              _start),
                          time(
                              'quant-local-to',
                              l('إلى UTC (غير شامل)', 'To UTC (exclusive)'),
                              _end),
                          if (range == null)
                            Text(l('اختر 400 إلى 2400 شمعة كاملة ضمن الأرشيف.',
                                'Choose 400–2,400 complete candles within this archive.')),
                        ],
                      )),
                  const SizedBox(height: 12),
                  PreviewHeading(
                      title: l('اختر استراتيجية Pine محفوظة',
                          'Choose a saved Pine strategy')),
                  if (_strategies.isEmpty)
                    Text(l('لا توجد استراتيجية بمعاملات افتراضية.',
                        'No saved strategy with default inputs.')),
                  for (final script in _strategies)
                    PreviewAction(
                        key: ValueKey('quant-local-strategy-${script.id}'),
                        label: script.title,
                        size: 48,
                        showLabel: true,
                        selected: identical(script, strategy),
                        onPressed: () => setState(() => _strategy = script)),
                  const SizedBox(height: 12),
                  PreviewAction(
                    key: const Key('quant-local-open-run'),
                    label: l('افتح جلسة البحث', 'Open research session'),
                    icon: Icons.insights_outlined,
                    size: 48,
                    showLabel: true,
                    selected: true,
                    onPressed: strategy == null || range == null || !_active
                        ? null
                        : () => unawaited(Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => Preview34QuantAgentRun(
                                      script: strategy,
                                      window: range,
                                      archiveHash: archive.hash,
                                      symbol: archive.symbol,
                                      interval: archive.interval,
                                      current: () => _active,
                                    )))),
                  ),
                ],
              ],
            )),
          ],
        )));
  }
}

final class _Archive {
  const _Archive(this.symbol, this.interval, this.hash, this.frame, this.start,
      this.end, this.synthetic);
  final String symbol, interval, hash;
  final int frame;
  final DateTime start, end;
  final bool synthetic;

  static _Archive decode(Map<String, dynamic> raw) {
    final archive = raw['archive'];
    if (archive is! Map<String, dynamic>) throw const FormatException();
    final symbol = archive['symbol'], frame = archive['timeframe_ms'];
    final hash = archive['archive_sha256'], from = archive['first_open_ms'];
    final until = archive['end_ms'];
    final interval = preview34Timeframes.entries
        .where((e) => e.value * 60000 == frame)
        .firstOrNull
        ?.key;
    if (!const ['BTCUSDT', 'ETHUSDT'].contains(symbol) ||
        frame is! int ||
        hash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
        from is! int ||
        until is! int ||
        from <= 0 ||
        until <= from ||
        interval == null ||
        from % frame != 0 ||
        until % frame != 0) {
      throw const FormatException();
    }
    final start = DateTime.fromMillisecondsSinceEpoch(from, isUtc: true);
    final end = DateTime.fromMillisecondsSinceEpoch(until, isUtc: true);
    return _Archive(symbol as String, interval, hash, frame, start, end,
        archive['data_classification'] == 'synthetic_test');
  }
}
