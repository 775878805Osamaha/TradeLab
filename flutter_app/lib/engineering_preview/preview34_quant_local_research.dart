import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_closed_candles.dart';
import 'preview34_history_archive.dart';
import 'preview34_quant_agent_run.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_ui.dart';
import 'preview34_session.dart';
import 'preview_deep_backtest.dart';

/// Quant Desk reuses the local editor and the host-admitted history catalog.
/// Desktop qualification remains separately opt-in.
class Preview34QuantLocalResearch extends StatefulWidget {
  const Preview34QuantLocalResearch({
    super.key,
    required this.current,
    this.captureOperation,
  });

  final bool Function() current;
  final bool Function() Function()? captureOperation;
  static const _workspace = String.fromEnvironment(
    'TRADELAB_RESEARCH_PINE_WORKSPACE',
  );
  static bool get available =>
      PreviewQuantResearchTransport.enabled &&
      (Platform.isAndroid || _workspace.startsWith('/'));

  @override
  State<Preview34QuantLocalResearch> createState() => _LocalResearchState();
}

class _LocalResearchState extends State<Preview34QuantLocalResearch>
    with WidgetsBindingObserver {
  final _start = TextEditingController(), _end = TextEditingController();
  final _archiveImporter = PreviewArchiveController();
  bool _openingArchive = false;
  List<PineWorkspaceScript> _strategies = const [];
  PineWorkspaceScript? _strategy;
  _Archive? _archive;
  List<_SavedResearch> _saved = const [];
  bool _reading = false;
  bool _reviewing = false;
  bool get _loading => _reading || _reviewing;
  bool _catalogued = false;
  String? _problem;
  bool get _active => mounted && widget.current();

  bool Function() _captureOperation() {
    final captured = widget.captureOperation?.call() ?? widget.current;
    return () => _active && captured();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _archiveImporter.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_active || _loading || !Preview34QuantLocalResearch.available) return;
    final current = _captureOperation();
    setState(() => _reading = true);
    try {
      final workspace = Platform.isAndroid
          ? await NativePreview34PineSession.loadResearchScripts()
          : await PineWorkspaceStore(
              File(Preview34QuantLocalResearch._workspace),
            ).load();
      if (!current()) return;
      final worker = await PreviewQuantResearchTransport.launch();
      try {
        final scripts = workspace.scripts
            .where(
              (script) =>
                  script.kind == PineLaneKind.strategy && script.inputs.isEmpty,
            )
            .toList();
        final bySource = {
          for (final script in scripts)
            sha256.convert(utf8.encode(script.source)).toString(): script,
        };
        final catalogued = (await worker.request('list'))['jobs'];
        if (catalogued is! List || catalogued.length > 32) {
          throw const FormatException('Unbounded research history');
        }
        final saved = [
          for (final row in catalogued)
            if (_SavedResearch.decode(row, bySource) case final run?) run,
        ];
        _Archive? archive;
        String? issue;
        try {
          archive = _Archive.decode(await worker.request('catalog'));
        } on PreviewQuantResearchError catch (error) {
          issue = error.code;
        }
        if (!current()) return;
        setState(() {
          _catalogued = true;
          final selected = _strategy?.id;
          final sameArchive = _archive?.hash == archive?.hash;
          _strategy = scripts
              .where((script) => script.id == selected)
              .firstOrNull;
          _strategies = scripts;
          _archive = archive;
          _problem = issue;
          _saved = saved;
          if (archive != null && !sameArchive) {
            final back = archive.end.subtract(
              Duration(milliseconds: 2400 * archive.frame),
            );
            _start.text = _utc(
              back.isAfter(archive.start) ? back : archive.start,
            );
            _end.text = _utc(archive.end);
          }
        });
      } finally {
        await worker.close();
      }
    } on Object catch (error) {
      if (current())
        setState(
          () => _problem = error is PreviewQuantResearchError
              ? error.code
              : 'unavailable',
        );
    } finally {
      if (mounted) {
        setState(() {
          _reading = false;
          if (!current() && _archive == null) _problem ??= 'unavailable';
        });
      }
    }
  }

  Future<void> _openArchive() async {
    if (!_active || _loading || _openingArchive) return;
    setState(() => _openingArchive = true);
    try {
      final recheck = await showPreviewResearchArchive(
        context,
        _archiveImporter,
      );
      if (recheck && _active) await _load();
    } finally {
      if (mounted) setState(() => _openingArchive = false);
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
        end.millisecondsSinceEpoch % archive.frame != 0)
      return null;
    final count = end.difference(start).inMilliseconds ~/ archive.frame;
    return count >= 400 && count <= 2400 ? (start: start, end: end) : null;
  }

  Future<void> _reviewRun(
    PineWorkspaceScript script,
    _Archive archive,
    PreviewDeepWindow window, {
    String? intent,
  }) async {
    final current = _captureOperation();
    if (!current()) return;
    if (_loading) return;
    Future<void>? release;
    final route = MaterialPageRoute<void>(
      builder: (_) => Preview34QuantAgentRun(
          onRelease: (pending) => release = pending,
          script: script,
          savedIntent: intent,
          window: window,
          archiveHash: archive.hash,
          symbol: archive.symbol,
          interval: archive.interval,
          current: current,
      ),
    );
    // Keep setup controls disabled until the exclusive worker is released.
    setState(() => _reviewing = true);
    try {
      await Navigator.push<void>(context, route);
      await route.completed;
      try {
        await release;
      } catch (_) {
        if (current()) setState(() => _problem = 'worker_busy');
        return;
      }
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
    if (current()) await _load();
  }

  Widget _overview(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final ready = _catalogued;
    final counts = _saved.fold(<String, int>{}, (counts, run) {
      counts.update(run.state, (n) => n + 1, ifAbsent: () => 1);
      return counts;
    });
    final active = (counts['running'] ?? 0) + (counts['queued'] ?? 0);
    final empty = l('غير متاح', 'Unavailable');
    final archive = _archive;
    Widget metric(String title, String data) => SizedBox(
      width: 130,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.bodySmall),
          Text(data, style: Theme.of(context).textTheme.titleLarge),
        ],
      ),
    );
    return WorkbenchSurface(
      key: const Key('quant-local-runtime-overview'),
      highlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewHeading(
            title: l('لوحة البحث المحلي', 'Local research dashboard'),
            subtitle: l(
              'استراتيجيات وسجل عامل البحث على هذا الجهاز',
              'Strategies and worker journal on this device',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              metric(
                l('استراتيجيات مؤهلة', 'Eligible strategies'),
                ready ? '${_strategies.length}' : empty,
              ),
              metric(
                l('جلسات نشطة', 'Active sessions'),
                ready ? '$active' : empty,
              ),
              metric(
                l('تقارير مكتملة', 'Completed reports'),
                ready ? '${counts['complete'] ?? 0}' : empty,
              ),
              metric(
                l('جلسات متوقفة', 'Paused sessions'),
                ready ? '${counts['paused'] ?? 0}' : empty,
              ),
            ],
          ),
          const SizedBox(height: 6),
          PreviewRow(
            title: l('مصدر البيانات', 'Data source'),
            subtitle: archive == null
                ? l(
                    'لم يُعتمد أرشيف في الفحص الحالي',
                    'No archive admitted in current check',
                  )
                : '${archive.symbol} · ${archive.interval} · Binance Spot',
          ),
          if (_loading) const LinearProgressIndicator(),
          PreviewAction(
            key: const Key('quant-local-refresh-dashboard'),
            label: l('حدّث سجل البحث', 'Refresh research journal'),
            icon: Icons.refresh,
            showLabel: true,
            onPressed: _active && !_loading ? () => unawaited(_load()) : null,
          ),
        ],
      ),
    );
  }

  String _savedState(BuildContext context, String state) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return switch (state) {
      'queued' => l('في الانتظار', 'Queued'),
      'running' => l('قيد التنفيذ', 'Running'),
      'paused' => l('متوقفة مؤقتًا', 'Paused'),
      'complete' => l('مكتملة', 'Complete'),
      'failed' => l('لم تنجح', 'Failed'),
      _ => l('محجوبة', 'Blocked'),
    };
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
          onChanged: (_) => setState(() {}),
        );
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
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                key: const Key('quant-app-research-setup'),
                padding: const EdgeInsets.all(16),
                children: [
                  _overview(context),
                  const SizedBox(height: 12),
                  if (_problem != null) ...[
                    Text(switch (_problem) {
                      'runtime_unqualified' => l(
                        'محرك البحث الأصلي غير مؤهّل في هذه النسخة.',
                        'Native research is not qualified in this build.',
                      ),
                      'archive_not_admitted' => l(
                        'لا يوجد أرشيف تاريخي معتمد للبحث على هذا الجهاز.',
                        'No admitted research archive is available on this device.',
                      ),
                      'worker_busy' => l(
                        'عامل البحث مشغول. أغلق الجلسة الأخرى ثم أعد المحاولة.',
                        'The worker is busy. Close the other session and retry.',
                      ),
                      _ => l(
                        'تعذّر فتح الأرشيف المؤهّل أو مكتبة Pine المحلية.',
                        'Could not open the admitted archive or the local Pine library.',
                      ),
                    }),
                    if (_problem == 'archive_not_admitted' &&
                        Platform.isAndroid)
                      PreviewAction(
                        label: l(
                          'استيراد أرشيف موقّع',
                          'Import signed archive',
                        ),
                        icon: Icons.file_open_outlined,
                        key: const ValueKey('quant-app-import-archive'),
                        showLabel: true,
                        onPressed: !_active || _loading || _openingArchive
                            ? null
                            : () => unawaited(_openArchive()),
                      ),
                    PreviewAction(
                      label: l('أعد المحاولة', 'Retry'),
                      showLabel: true,
                      onPressed: _loading ? null : () => unawaited(_load()),
                    ),
                  ],
                  if (_saved.isNotEmpty) ...[
                    PreviewHeading(title: l('جلسات محفوظة', 'Saved sessions')),
                    for (final run in _saved)
                      PreviewRow(
                        key: ValueKey('quant-saved-research-${run.intent}'),
                        title: run.script.title,
                        subtitle:
                            '${_savedState(context, run.state)} · ${run.archive.symbol} · ${run.archive.interval} · ${_utc(run.archive.start)}',
                        trailing: const Icon(Icons.folder_open_outlined),
                        onTap: !_active || _loading
                            ? null
                            : () => unawaited(
                                _reviewRun(run.script, run.archive, (
                                  start: run.archive.start,
                                  end: run.archive.end,
                                ), intent: run.intent),
                              ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (archive != null && _problem == null) ...[
                    WorkbenchSurface(
                      highlight: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PreviewHeading(
                            title: l('السوق والأرشيف', 'Market and archive'),
                            subtitle:
                                '${archive.symbol} · ${archive.interval} · Binance Spot',
                          ),
                          Text(
                            archive.synthetic
                                ? l(
                                    'بيانات اختبار اصطناعية',
                                    'Synthetic test data',
                                  )
                                : l(
                                    'أرشيف مغلق ثبّته المضيف؛ لا أسعار مباشرة.',
                                    'Host-pinned closed archive; not live quotes.',
                                  ),
                          ),
                          time(
                            'quant-local-from',
                            l('من UTC', 'From UTC'),
                            _start,
                          ),
                          time(
                            'quant-local-to',
                            l('إلى UTC (غير شامل)', 'To UTC (exclusive)'),
                            _end,
                          ),
                          if (range == null)
                            Text(
                              l(
                                'اختر 400 إلى 2400 شمعة كاملة ضمن الأرشيف.',
                                'Choose 400–2,400 complete candles within this archive.',
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    PreviewHeading(
                      title: l(
                        'اختر استراتيجية Pine محفوظة',
                        'Choose a saved Pine strategy',
                      ),
                    ),
                    if (_strategies.isEmpty)
                      Text(
                        l(
                          'لا توجد استراتيجية بمعاملات افتراضية.',
                          'No saved strategy with default inputs.',
                        ),
                      ),
                    for (final script in _strategies)
                      PreviewAction(
                        key: ValueKey('quant-local-strategy-${script.id}'),
                        label: script.title,
                        size: 48,
                        showLabel: true,
                        selected: identical(script, strategy),
                        onPressed: () => setState(() => _strategy = script),
                      ),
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
                          : () =>
                                unawaited(_reviewRun(strategy, archive, range)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _Archive {
  const _Archive(
    this.symbol,
    this.interval,
    this.hash,
    this.frame,
    this.start,
    this.end,
    this.synthetic,
  );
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
    return _Archive(
      symbol as String,
      interval,
      hash,
      frame,
      start,
      end,
      archive['data_classification'] == 'synthetic_test',
    );
  }
}

// A saved phase may be reopened after the archive is removed. Restarting an
// incomplete phase still requires the worker to re-admit the original archive.
final class _SavedResearch {
  const _SavedResearch(this.intent, this.script, this.archive, this.state);
  final String intent, state;
  final PineWorkspaceScript script;
  final _Archive archive;

  static _SavedResearch? decode(
    Object? raw,
    Map<String, PineWorkspaceScript> scripts,
  ) {
    if (raw is! Map<String, dynamic> ||
        !const [
          'queued',
          'running',
          'paused',
          'complete',
          'blocked',
          'failed',
        ].contains(raw['state']) ||
        const [
          'qualification',
          'holdout_read',
          'risk_approval',
          'paper_eligible',
          'execution_allowed',
          'live_order_authority',
        ].any((key) => raw[key] != false)) {
      return null;
    }
    final intent = raw['intent'], scope = raw['scope'];
    final script = scripts[raw['source_sha256']];
    if (script == null ||
        intent is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(intent) ||
        scope is! Map<String, dynamic> ||
        scope['provider'] != 'binance' ||
        scope['venue'] != 'spot' ||
        !const ['synthetic_test', 'host_attributed_archive'].contains(raw['data_classification']))
      return null;
    try {
      return _SavedResearch(
        intent,
        script,
        _Archive.decode({
          'archive': {
            'symbol': scope['symbol'],
            'timeframe_ms': scope['timeframe_ms'],
            'first_open_ms': scope['start_ms'],
            'end_ms': scope['end_ms'],
            'archive_sha256': raw['archive_sha256'],
            'data_classification': raw['data_classification'],
          },
        }),
        raw['state'] as String,
      );
    } on Object {
      return null;
    }
  }
}

/// Same saved-job decoder and full agent review as the Quant Desk. No start,
/// model call, approval or resume operation is sent from the assistant.
Future<Preview34QuantAgentRun?> chartAgentReview({
  required String symbol,
  required String interval,
  required int closeMs,
  required Iterable<PineWorkspaceScript> scripts,
  required bool Function() current,
  Future<List<dynamic>> Function()? readIndex,
}) async {
  if (!current() || !const ['BINANCE:BTCUSDT', 'BINANCE:ETHUSDT'].contains(symbol)) {
    return null;
  }
  final revisions = {
    for (final s in scripts)
      if (s.kind == PineLaneKind.strategy && s.inputs.isEmpty)
        sha256.convert(utf8.encode(s.source)).toString(): s,
  };
  if (revisions.isEmpty) return null;
  Future<List<dynamic>> index() async {
    final client = await PreviewQuantResearchTransport.launch();
    try {
      if (!current()) return const [];
      final jobs = (await client.request('list'))['jobs'];
      if (jobs is! List) throw const FormatException('Invalid research index');
      return jobs;
    } finally {
      await client.close();
    }
  }

  final rows = await (readIndex ?? index)().timeout(const Duration(seconds: 12));
  if (!current() || rows.length > 32) return null;
  _SavedResearch? best;
  for (final row in rows) {
    final saved = _SavedResearch.decode(row, revisions);
    if (saved == null || saved.state != 'complete') continue;
    final archive = saved.archive;
    final bars = archive.end.difference(archive.start).inMilliseconds ~/ archive.frame;
    if ('BINANCE:${archive.symbol}' != symbol || archive.interval != interval ||
        archive.end.millisecondsSinceEpoch > closeMs || bars < 400 || bars > 2400 ||
        (best != null && !archive.end.isAfter(best.archive.end))) continue;
    best = saved;
  }
  if (best == null) return null;
  final a = best.archive;
  return Preview34QuantAgentRun(
    script: best.script, archiveHash: a.hash, symbol: a.symbol, interval: interval,
    window: (start: a.start, end: a.end), current: current, savedIntent: best.intent,
  );
}
