import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../pine_runtime/pine_workspace.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_closed_candles.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_quant_cash_comparison.dart';
import 'preview34_quant_session_review.dart';
import 'preview34_ui.dart';
import 'preview_deep_backtest.dart';

/// A saved agent session and its Pine receipt must describe the same
/// experiment, strategy and dataset before showing metrics side by side.
bool preview34AgentReceiptMatches(Map<String, dynamic> context,
    Map<String, dynamic>? receipt, String sourceHash) {
  final digest = RegExp(r'^[0-9a-f]{64} Pine revision and the exact mounted archive window.
/// This page has no order, risk-approval or token-management capability.
final class Preview34QuantAgentRun extends StatefulWidget {
  const Preview34QuantAgentRun({
    super.key,
    required this.script,
    required this.window,
    required this.archiveHash,
    required this.symbol,
    required this.interval,
    required this.current,
    this.savedIntent,
    this.onRelease,
  });

  final PineWorkspaceScript script;
  final PreviewDeepWindow window;
  final String archiveHash;
  final String symbol, interval;
  final bool Function() current;
  final String? savedIntent;
  final void Function(Future<void>)? onRelease;

  @override
  State<Preview34QuantAgentRun> createState() => _AgentRunState();
}

class _AgentRunState extends State<Preview34QuantAgentRun>
    with WidgetsBindingObserver {
  static const _roles = [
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
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static const _noAuthority = [
    'qualification',
    'holdout_read',
    'risk_approval',
    'paper_eligible',
    'execution_allowed',
    'live_order_authority',
  ];

  PreviewQuantResearchTransport? _client;
  Timer? _poll;
  Map<String, dynamic>? _job, _journey;
  String? _warning;
  bool _busy = false;
  bool _closing = false;
  bool get _active => mounted && !_closing && widget.current();
  bool get _running => const ['queued', 'running'].contains(_job?['state']);
  String? get _id => (_job?['intent'] as String?) ?? widget.savedIntent;
  Map<String, Object> get _scope => {
        'provider': 'binance',
        'venue': 'spot',
        'symbol': widget.symbol,
        'timeframe_ms': (preview34Timeframes[widget.interval] ?? 0) * 60000,
        'start_ms': widget.window.start.millisecondsSinceEpoch,
        'end_ms': widget.window.end.millisecondsSinceEpoch,
      };
  String get _sourceHash =>
      sha256.convert(utf8.encode(widget.script.source)).toString();
  String get _archiveHash => widget.archiveHash;
  bool get _eligible =>
      widget.script.inputs.isEmpty &&
      _digest.hasMatch(_archiveHash) &&
      widget.window.start.isBefore(widget.window.end);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (PreviewQuantResearchTransport.enabled && _eligible) {
      unawaited(_request(widget.savedIntent == null ? 'list' : 'read'));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _closing = true;
      _poll?.cancel();
      final client = _client;
      _client = null;
      client?.close().ignore();
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closing = true;
    _poll?.cancel();
    final pending = _client?.close();
    if (pending != null) {
      pending.ignore();
      widget.onRelease?.call(pending);
    }
    super.dispose();
  }

  Map<String, dynamic>? _map(Object? raw) =>
      raw is Map<String, dynamic> ? raw : null;

  bool _matches(Map<String, dynamic> job) {
    final s = _map(job['scope']);
    final id = job['intent'];
    return s != null &&
        _noAuthority.every((key) => job[key] == false) &&
        _scope.entries.every((e) => s[e.key] == e.value) &&
        job['archive_sha256'] == _archiveHash &&
        job['source_sha256'] == _sourceHash &&
        id is String &&
        _digest.hasMatch(id) &&
        const ['queued', 'running', 'paused', 'complete', 'blocked', 'failed']
            .contains(job['state']);
  }

  void _take(Map<String, dynamic> job) {
    if (!_matches(job) || (_id != null && job['intent'] != _id)) {
      throw const PreviewQuantResearchError('scope_mismatch');
    }
    final journey = _map(job['journey']);
    if (job['journey'] != null &&
        (journey == null ||
            journey['schema'] != 'tradelab.quant.desk-agent-journey.v1' ||
            _noAuthority.any((key) => journey[key] != false) ||
            _map(_map(journey['session'])?['context'])?['symbol'] !=
                widget.symbol)) {
      throw const PreviewQuantResearchError('invalid_reply');
    }
    if (job['state'] == 'complete') {
      final session = _map(journey?['session']);
      final ctx = _map(session?['context']);
      final opinions = session?['opinions'];
      final observed = DateTime.tryParse('${ctx?['observed_through']}');
      if (ctx == null ||
          !preview34AgentReceiptMatches(ctx, _map(job['pine_report']), _sourceHash) ||
          journey?['state'] != 'complete' || session?['state'] != 'complete' ||
          ctx?['scope'] != 'local_binance_spot_development_only' ||
          observed == null || !observed.isUtc || observed.isAfter(widget.window.end) ||
          !observed.isAfter(widget.window.start) ||
          opinions is! List || opinions.length != _roles.length) {
        throw const PreviewQuantResearchError('invalid_reply');
      }
      final roles = <String, Map<String, dynamic>>{};
      var previous = session?['session_sha256'];
      for (final (i, row) in opinions.indexed) {
        final item = _map(row);
        final alias = item?['alias'];
        final hash = item?['artifact_sha256'];
        if (item == null || alias is! String || !_roles.contains(alias) ||
            roles.containsKey(alias) || item['kind'] != 'deterministic_local' ||
            item['sequence'] != i || item['previous_sha256'] != previous ||
            item['session_sha256'] != session?['session_sha256'] ||
            previous is! String || !_digest.hasMatch(previous) ||
            hash is! String || !_digest.hasMatch(hash) ||
            !const ['blocked','evaluated'].contains(item['status']) ||
            const ['qualification','paper_eligible','risk_approval','live_order_authority']
                .any((key) => item[key] != false)) {
          throw const PreviewQuantResearchError('invalid_reply');
        }
        roles[alias] = item;
        previous = hash;
      }
      if (roles['risk']?['disposition'] != 'veto' ||
          _map(roles['risk']?['details'])?['execution_veto'] != true ||
          _map(roles['chief']?['consumed'])?['risk'] != roles['risk']?['artifact_sha256'] ||
          _map(roles['journal']?['details'])?['decision'] != roles['chief']?['disposition']) {
        throw const PreviewQuantResearchError('invalid_reply');
      }
    }
    setState(() {
      _job = job;
      _journey = journey;
    });
  }

  Future<void> _request(String op) async {
    if (!_active ||
        _busy ||
        !_eligible ||
        !PreviewQuantResearchTransport.enabled) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _warning = null;
    });
    try {
      final client = _client ?? await PreviewQuantResearchTransport.launch();
      if (!_active) {
        await client.close();
        return;
      }
      _client = client;
      if (op == 'list') {
        final available = (await client.request('list'))['jobs'];
        if (!_active) return;
        if (available is! List || available.length > 256) {
          throw const PreviewQuantResearchError('invalid_reply');
        }
        for (final item in available) {
          if (item is Map<String, dynamic> && _matches(item)) {
            final stored =
                await client.request('read', {'intent': item['intent']});
            if (_active) {
              if (stored['intent'] != item['intent']) {
                throw const PreviewQuantResearchError('scope_mismatch');
              }
              _take(stored);
            }
            break;
          }
        }
      } else {
        final args = op == 'start'
            ? <String, Object?>{
                'source': widget.script.source,
                'inputs': widget.script.inputs,
                'scope': _scope,
                'archive_sha256': _archiveHash,
              }
            : <String, Object?>{'intent': _id};
        final result = await client.request(op, args);
        if (_active) _take(result);
      }
    } on Object catch (error) {
      if (_active) {
        setState(() {
          _warning = error is PreviewQuantResearchError ? error.code : 'unavailable';
          _journey = null;
          _job = null;
        });
        final old = _client;
        _client = null;
        await old?.close();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      if (_active && _running && _warning == null) {
        _poll = Timer(const Duration(milliseconds: 350),
            () => unawaited(_request('read')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String state(Object? value) => switch (value) {
          'queued' => l('في قائمة الانتظار', 'Queued'),
          'running' => l('قيد التنفيذ', 'Running'),
          'paused' => l('متوقف مؤقتًا', 'Paused'),
          'complete' => l('محفوظ', 'Saved'),
          'blocked' => l('محجوب', 'Blocked'),
          'failed' => l('لم ينجح', 'Failed'),
          'evaluated' => l('تم التحليل', 'Evaluated'),
          _ => l('لم يبدأ', 'Not started'),
        };
    String stage(Object? value) => switch (value) {
          'admission' => l('التحقق من النطاق', 'Checking scope'),
          'snapshot' => l('فتح الأرشيف المؤهّل', 'Opening admitted archive'),
          'pine' => l('تشغيل Pine', 'Running Pine'),
          'agents' => l('تشغيل أدوار البحث', 'Running research roles'),
          'comparison' => l('مقارنة مسارات البحث', 'Comparing policies'),
          'complete' => l('حفظ التقرير', 'Report saved'),
          _ => '',
        };
    String reason(Object? value) => switch (value) {
          'no_verified_onchain_capture' => l(
              'لا توجد لقطة On-chain موثقة لهذا البحث.',
              'No verified on-chain capture for this run.'),
          'no_admitted_news_or_sentiment_source' => l(
              'لا يوجد مصدر أخبار أو مشاعر مؤهّل.',
              'No admitted news or sentiment source.'),
          'verified_pine_execution_missing' => l(
              'لا يوجد تشغيل Pine موثّق لهذا الدور.',
              'Verified Pine execution is missing.'),
          'development_only' =>
            l('بيانات تطوير فقط.', 'Development data only.'),
          'independent_validation_absent' =>
            l('التحقق المستقل غير متوفر.', 'Independent validation is absent.'),
          'closed_ohlcv_only' =>
            l('شموع OHLCV مغلقة فقط.', 'Closed OHLCV only.'),
          'risk_veto_stands' => l('رفض المخاطر قائم.', 'Risk veto stands.'),
          'no_order_created' => l('لم يُنشأ أي أمر.', 'No order was created.'),
          _ => l('التفاصيل في سجل الأدلة.', 'See the evidence record.'),
        };
    final palette = PreviewPalette.of(context);
    final session = _map(_journey?['session']);
    final opinions = session?['opinions'] as List? ?? const [];
    final roles = {
      for (final entry in opinions.take(10))
        if (entry is Map<String, dynamic> && _roles.contains(entry['alias']))
          entry['alias'] as String: entry,
    };
    final analytics = _map(_job?['analytics']);
    final forward = analytics?['authoritative_execution'] == false
        ? (analytics?['forward'] as List?)
        : null;
    final backtest = _job?['state'] == 'complete' ? _map(_job?['pine_report']) : null;
    final pine =
        backtest?['executed'] == true && backtest?['paper_eligible'] == false
            ? _map(backtest?['backtest'])
            : null;
    final terms = _map(analytics?['conditions']);
    final canUse =
        PreviewQuantResearchTransport.enabled && _eligible && _active;
    Widget action(String key, String label, IconData icon, VoidCallback? run) =>
        PreviewAction(
            key: Key(key),
            label: label,
            onPressed: run,
            size: 48,
            showLabel: true,
            icon: icon);
    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
          title: l('جلسة الوكلاء', 'Agent research'),
          actions: [
            action('quant-agent-back', l('رجوع', 'Back'), Icons.arrow_back,
                () => Navigator.of(context).pop()),
          ],
        ),
        Expanded(
            child: ListView(
          key: const Key('quant-agent-scroll'),
          padding: const EdgeInsets.all(16),
          children: [
            WorkbenchSurface(
                highlight: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PreviewHeading(
                        title: widget.script.title,
                        subtitle: '${widget.symbol} · ${widget.interval}'),
                    WorkbenchUtcStamp(
                        widget.window.start.toUtc().toIso8601String()),
                    WorkbenchUtcStamp(
                        widget.window.end.toUtc().toIso8601String()),
                    const SizedBox(height: 8),
                    Text(l(
                        'بحث محلي حتمي. لا يستخدم نموذجًا لغويًا ولا يمنح إذنًا بالتنفيذ.',
                        'Deterministic local research. No language model or execution authority.')),
                    if (_job?['data_classification'] == 'synthetic_test')
                      Text(l('أرشيف اختبار اصطناعي', 'Synthetic test archive')),
                    Text('${state(_job?['state'])} · ${stage(_job?['stage'])}',
                        key: const Key('quant-agent-state')),
                    if (_running) const LinearProgressIndicator(),
                    if (!canUse)
                      Text(!_eligible
                          ? l('يتطلب نطاقًا محفوظًا ومعاملات Pine الافتراضية.',
                              'Requires a saved scope and default Pine inputs.')
                          : l('عامل البحث الأصلي غير مؤهّل لهذا الجهاز.',
                              'Native research worker is not qualified on this device.')),
                    if (_warning != null || _job?['error'] != null)
                      Text(
                          l('تعذّر إكمال هذه المرحلة. لا تُعرض نتيجة غير مؤكّدة.',
                              'This stage could not finish. No unverified result is shown.'),
                          key: const Key('quant-agent-error')),
                    if (canUse)
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        if (_job == null && widget.savedIntent == null)
                          action(
                              'quant-agent-start',
                              l('شغّل البحث', 'Run research'),
                              Icons.play_arrow,
                              _busy
                                  ? null
                                  : () => unawaited(_request('start'))),
                        if (_running)
                          action(
                              'quant-agent-pause',
                              l('أوقف مؤقتًا', 'Pause'),
                              Icons.pause,
                              _busy
                                  ? null
                                  : () => unawaited(_request('pause'))),
                        if (_job?['state'] == 'paused')
                          action(
                              'quant-agent-resume',
                              l('استأنف', 'Resume'),
                              Icons.play_arrow,
                              _busy
                                  ? null
                                  : () => unawaited(_request('resume'))),
                        action(
                            'quant-agent-reopen',
                            l('أعد قراءة السجل', 'Reload saved report'),
                            Icons.folder_open,
                            _busy
                                ? null
                                : () => unawaited(
                                    _request(_id == null ? 'list' : 'read'))),
                      ]),
                  ],
                )),
            const SizedBox(height: 12),
            Preview34QuantSessionReview(
              roles: roles,
              contextReceipt: _map(session?['context']),
              backtest: pine,
            ),
            const SizedBox(height: 12),
            PreviewHeading(
                title: l('نتائج الأدوار والأدلة', 'Roles and evidence'),
                subtitle: '${roles.length}/10'),
            for (final alias in _roles)
              PreviewRow(
                key: ValueKey('quant-agent-role-$alias'),
                title:
                    '${alias.toUpperCase()} · ${state(roles[alias]?['status'])}',
                subtitle: (roles[alias]?['reason_codes'] as List? ?? const [])
                    .take(4)
                    .map(reason)
                    .join(' '),
                onTap: roles[alias] == null
                    ? null
                    : () {
                        final role = roles[alias]!;
                        final evidence =
                            (role['evidence_sha256'] as List? ?? const [])
                                .whereType<String>()
                                .where(_digest.hasMatch)
                                .take(8);
                        final links = _map(role['consumed'])
                                ?.keys
                                .where(_roles.contains) ??
                            const <String>[];
                        unawaited(showPreviewPanel<void>(
                            context,
                            alias.toUpperCase(),
                            Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(state(role['status'])),
                                  for (final code
                                      in (role['reason_codes'] as List? ??
                                              const [])
                                          .take(6))
                                    Text(reason(code)),
                                  if (links.isNotEmpty)
                                    Text(l('يعتمد على: ', 'Depends on: ') +
                                        links.join(', ').toUpperCase()),
                                  if (evidence.isNotEmpty)
                                    Text(l('مراجع الأدلة المحلية',
                                        'Local evidence references')),
                                  for (final hash in evidence)
                                    SelectableText(hash,
                                        textDirection: TextDirection.ltr),
                                ]),
                            fitContent: true));
                      },
              ),
            if (pine != null) ...[
              const SizedBox(height: 12),
              WorkbenchSurface(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PreviewHeading(
                      title: l('اختبار الاستراتيجية المختارة',
                          'Selected strategy backtest')),
                  PreviewRow(
                    key: const Key('quant-agent-pine-result'),
                    title: l('صفقات مغلقة: ${pine['closed_trades']}',
                        'Closed trades: ${pine['closed_trades']}'),
                    subtitle: l(
                        'شموع: ${pine['bars']} · صافي: ${pine['final_net_profit']}',
                        'Candles: ${pine['bars']} · Net: ${pine['final_net_profit']}'),
                  ),
                ],
              )),
            ],
            if (_map(session?['context'])?['experiment_sha256']
                case final String experiment
                when _job?['state'] == 'complete' &&
                    _id != null &&
                    _digest.hasMatch(experiment)) ...[
              const SizedBox(height: 12),
              Preview34QuantCashComparison(
                experiment: experiment,
                job: _id!,
                call: (op, args) {
                  final client = _client;
                  if (!_active || client == null) {
                    return Future.error(
                        const PreviewQuantResearchError('unavailable'));
                  }
                  return client.request(op, {...args, 'intent': _id});
                },
              ),
            ],
            if (forward != null && forward.isNotEmpty) ...[
              const SizedBox(height: 12),
              PreviewHeading(
                  key: const Key('quant-agent-analytics'),
                  title: l('مقارنة سياسات البحث', 'Research policy comparison'),
                  subtitle: l(
                      'محرك Pine واحد · بيانات تطوير · ليست الاستراتيجية المختارة',
                      'One Pine engine · Development data · Not the selected strategy')),
              if (terms != null)
                PreviewRow(
                  title: l('شروط موحّدة للمقارنة فقط',
                      'Shared comparison terms only'),
                  subtitle: l(
                      'عمولة التعبئة: ${terms['commission_pct_per_fill']}% · الانزلاق: ${terms['slippage_ticks']} تكة',
                      'Commission per fill: ${terms['commission_pct_per_fill']}% · Slippage: ${terms['slippage_ticks']} ticks'),
                ),
              for (final item in forward.take(3))
                if (_map(item) case final metrics?)
                  PreviewRow(
                      title: switch (metrics['arm']) {
                        'zero' => l('خط أساس', 'Baseline'),
                        'single' => l('سياسة واحدة', 'Single policy'),
                        _ => l('سياسات متعددة', 'Multiple policies'),
                      },
                      subtitle: metrics['window'] == null
                          ? l('امتنعت السياسة عن اختيار استراتيجية.',
                              'Policy abstained; no strategy selected.')
                          : l('صافي المحاكاة: ${metrics['net_profit']} · الصفقات: ${metrics['closed_trades']}',
                              'Simulated net: ${metrics['net_profit']} · Closed trades: ${metrics['closed_trades']}')),
              Text(l(
                  'لم تُشغّل QuantStats أو VectorBT أو Freqtrade في هذا المسار.',
                  'QuantStats, VectorBT and Freqtrade did not run in this journey.')),
            ],
          ],
        )),
      ])),
    );
  }
}
);
  if (receipt == null ||
      receipt['schema'] != 'tradelab.quant.intent-backtest.v1' ||
      receipt['scope'] != 'local_binance_spot_development_only' ||
      receipt['paper_eligible'] != false || receipt['validation_performed'] != false ||
      !digest.hasMatch(sourceHash)) return false;
  for (final pair in const [
    ('experiment_sha256', 'experiment_sha256'),
    ('strategy_revision_sha256', 'strategy_revision_sha256'),
    ('data_sha256', 'development_data_sha256'),
  ]) {
    final pin = context[pair.$1];
    if (pin is! String || !digest.hasMatch(pin) || receipt[pair.$2] != pin) return false;
  }
  final result = receipt['backtest'];
  if (receipt['executed'] == false) {
    return receipt.containsKey('backtest') && result == null &&
        const ['COMPILE_REJECTED', 'BACKTEST_REJECTED'].contains(receipt['status']);
  }
  return receipt['executed'] == true && receipt['status'] == 'BACKTESTED' &&
      result is Map<String, dynamic> && result['source_sha256'] == sourceHash;
}

/// Tied to one saved Pine revision and the exact mounted archive window.
/// This page has no order, risk-approval or token-management capability.
final class Preview34QuantAgentRun extends StatefulWidget {
  const Preview34QuantAgentRun({
    super.key,
    required this.script,
    required this.window,
    required this.archiveHash,
    required this.symbol,
    required this.interval,
    required this.current,
    this.savedIntent,
    this.onRelease,
  });

  final PineWorkspaceScript script;
  final PreviewDeepWindow window;
  final String archiveHash;
  final String symbol, interval;
  final bool Function() current;
  final String? savedIntent;
  final void Function(Future<void>)? onRelease;

  @override
  State<Preview34QuantAgentRun> createState() => _AgentRunState();
}

class _AgentRunState extends State<Preview34QuantAgentRun>
    with WidgetsBindingObserver {
  static const _roles = [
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
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static const _noAuthority = [
    'qualification',
    'holdout_read',
    'risk_approval',
    'paper_eligible',
    'execution_allowed',
    'live_order_authority',
  ];

  PreviewQuantResearchTransport? _client;
  Timer? _poll;
  Map<String, dynamic>? _job, _journey;
  String? _warning;
  bool _busy = false;
  bool _closing = false;
  bool get _active => mounted && !_closing && widget.current();
  bool get _running => const ['queued', 'running'].contains(_job?['state']);
  String? get _id => (_job?['intent'] as String?) ?? widget.savedIntent;
  Map<String, Object> get _scope => {
        'provider': 'binance',
        'venue': 'spot',
        'symbol': widget.symbol,
        'timeframe_ms': (preview34Timeframes[widget.interval] ?? 0) * 60000,
        'start_ms': widget.window.start.millisecondsSinceEpoch,
        'end_ms': widget.window.end.millisecondsSinceEpoch,
      };
  String get _sourceHash =>
      sha256.convert(utf8.encode(widget.script.source)).toString();
  String get _archiveHash => widget.archiveHash;
  bool get _eligible =>
      widget.script.inputs.isEmpty &&
      _digest.hasMatch(_archiveHash) &&
      widget.window.start.isBefore(widget.window.end);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (PreviewQuantResearchTransport.enabled && _eligible) {
      unawaited(_request(widget.savedIntent == null ? 'list' : 'read'));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _closing = true;
      _poll?.cancel();
      final client = _client;
      _client = null;
      client?.close().ignore();
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closing = true;
    _poll?.cancel();
    final pending = _client?.close();
    if (pending != null) {
      pending.ignore();
      widget.onRelease?.call(pending);
    }
    super.dispose();
  }

  Map<String, dynamic>? _map(Object? raw) =>
      raw is Map<String, dynamic> ? raw : null;

  bool _matches(Map<String, dynamic> job) {
    final s = _map(job['scope']);
    final id = job['intent'];
    return s != null &&
        _noAuthority.every((key) => job[key] == false) &&
        _scope.entries.every((e) => s[e.key] == e.value) &&
        job['archive_sha256'] == _archiveHash &&
        job['source_sha256'] == _sourceHash &&
        id is String &&
        _digest.hasMatch(id) &&
        const ['queued', 'running', 'paused', 'complete', 'blocked', 'failed']
            .contains(job['state']);
  }

  void _take(Map<String, dynamic> job) {
    if (!_matches(job) || (_id != null && job['intent'] != _id)) {
      throw const PreviewQuantResearchError('scope_mismatch');
    }
    final journey = _map(job['journey']);
    if (job['journey'] != null &&
        (journey == null ||
            journey['schema'] != 'tradelab.quant.desk-agent-journey.v1' ||
            _noAuthority.any((key) => journey[key] != false) ||
            _map(_map(journey['session'])?['context'])?['symbol'] !=
                widget.symbol)) {
      throw const PreviewQuantResearchError('invalid_reply');
    }
    if (job['state'] == 'complete') {
      final session = _map(journey?['session']);
      final ctx = _map(session?['context']);
      final opinions = session?['opinions'];
      final observed = DateTime.tryParse('${ctx?['observed_through']}');
      if (journey?['state'] != 'complete' || session?['state'] != 'complete' ||
          ctx?['scope'] != 'local_binance_spot_development_only' ||
          observed == null || !observed.isUtc || observed.isAfter(widget.window.end) ||
          !observed.isAfter(widget.window.start) ||
          opinions is! List || opinions.length != _roles.length) {
        throw const PreviewQuantResearchError('invalid_reply');
      }
      final roles = <String, Map<String, dynamic>>{};
      var previous = session?['session_sha256'];
      for (final (i, row) in opinions.indexed) {
        final item = _map(row);
        final alias = item?['alias'];
        final hash = item?['artifact_sha256'];
        if (item == null || alias is! String || !_roles.contains(alias) ||
            roles.containsKey(alias) || item['kind'] != 'deterministic_local' ||
            item['sequence'] != i || item['previous_sha256'] != previous ||
            item['session_sha256'] != session?['session_sha256'] ||
            previous is! String || !_digest.hasMatch(previous) ||
            hash is! String || !_digest.hasMatch(hash) ||
            !const ['blocked','evaluated'].contains(item['status']) ||
            const ['qualification','paper_eligible','risk_approval','live_order_authority']
                .any((key) => item[key] != false)) {
          throw const PreviewQuantResearchError('invalid_reply');
        }
        roles[alias] = item;
        previous = hash;
      }
      if (roles['risk']?['disposition'] != 'veto' ||
          _map(roles['risk']?['details'])?['execution_veto'] != true ||
          _map(roles['chief']?['consumed'])?['risk'] != roles['risk']?['artifact_sha256'] ||
          _map(roles['journal']?['details'])?['decision'] != roles['chief']?['disposition']) {
        throw const PreviewQuantResearchError('invalid_reply');
      }
    }
    setState(() {
      _job = job;
      _journey = journey;
    });
  }

  Future<void> _request(String op) async {
    if (!_active ||
        _busy ||
        !_eligible ||
        !PreviewQuantResearchTransport.enabled) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _warning = null;
    });
    try {
      final client = _client ?? await PreviewQuantResearchTransport.launch();
      if (!_active) {
        await client.close();
        return;
      }
      _client = client;
      if (op == 'list') {
        final available = (await client.request('list'))['jobs'];
        if (!_active) return;
        if (available is! List || available.length > 256) {
          throw const PreviewQuantResearchError('invalid_reply');
        }
        for (final item in available) {
          if (item is Map<String, dynamic> && _matches(item)) {
            final stored =
                await client.request('read', {'intent': item['intent']});
            if (_active) {
              _take(stored);
            }
            break;
          }
        }
      } else {
        final args = op == 'start'
            ? <String, Object?>{
                'source': widget.script.source,
                'inputs': widget.script.inputs,
                'scope': _scope,
                'archive_sha256': _archiveHash,
              }
            : <String, Object?>{'intent': _id};
        final result = await client.request(op, args);
        if (_active) _take(result);
      }
    } on Object catch (error) {
      if (_active) {
        setState(() {
          _warning = error is PreviewQuantResearchError ? error.code : 'unavailable';
          _journey = null;
          _job = null;
        });
        final old = _client;
        _client = null;
        await old?.close();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      if (_active && _running && _warning == null) {
        _poll = Timer(const Duration(milliseconds: 350),
            () => unawaited(_request('read')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String state(Object? value) => switch (value) {
          'queued' => l('في قائمة الانتظار', 'Queued'),
          'running' => l('قيد التنفيذ', 'Running'),
          'paused' => l('متوقف مؤقتًا', 'Paused'),
          'complete' => l('محفوظ', 'Saved'),
          'blocked' => l('محجوب', 'Blocked'),
          'failed' => l('لم ينجح', 'Failed'),
          'evaluated' => l('تم التحليل', 'Evaluated'),
          _ => l('لم يبدأ', 'Not started'),
        };
    String stage(Object? value) => switch (value) {
          'admission' => l('التحقق من النطاق', 'Checking scope'),
          'snapshot' => l('فتح الأرشيف المؤهّل', 'Opening admitted archive'),
          'pine' => l('تشغيل Pine', 'Running Pine'),
          'agents' => l('تشغيل أدوار البحث', 'Running research roles'),
          'comparison' => l('مقارنة مسارات البحث', 'Comparing policies'),
          'complete' => l('حفظ التقرير', 'Report saved'),
          _ => '',
        };
    String reason(Object? value) => switch (value) {
          'no_verified_onchain_capture' => l(
              'لا توجد لقطة On-chain موثقة لهذا البحث.',
              'No verified on-chain capture for this run.'),
          'no_admitted_news_or_sentiment_source' => l(
              'لا يوجد مصدر أخبار أو مشاعر مؤهّل.',
              'No admitted news or sentiment source.'),
          'verified_pine_execution_missing' => l(
              'لا يوجد تشغيل Pine موثّق لهذا الدور.',
              'Verified Pine execution is missing.'),
          'development_only' =>
            l('بيانات تطوير فقط.', 'Development data only.'),
          'independent_validation_absent' =>
            l('التحقق المستقل غير متوفر.', 'Independent validation is absent.'),
          'closed_ohlcv_only' =>
            l('شموع OHLCV مغلقة فقط.', 'Closed OHLCV only.'),
          'risk_veto_stands' => l('رفض المخاطر قائم.', 'Risk veto stands.'),
          'no_order_created' => l('لم يُنشأ أي أمر.', 'No order was created.'),
          _ => l('التفاصيل في سجل الأدلة.', 'See the evidence record.'),
        };
    final palette = PreviewPalette.of(context);
    final session = _map(_journey?['session']);
    final opinions = session?['opinions'] as List? ?? const [];
    final roles = {
      for (final entry in opinions.take(10))
        if (entry is Map<String, dynamic> && _roles.contains(entry['alias']))
          entry['alias'] as String: entry,
    };
    final analytics = _map(_job?['analytics']);
    final forward = analytics?['authoritative_execution'] == false
        ? (analytics?['forward'] as List?)
        : null;
    final backtest = _map(_job?['pine_report']);
    final pine =
        backtest?['executed'] == true && backtest?['paper_eligible'] == false
            ? _map(backtest?['backtest'])
            : null;
    final terms = _map(analytics?['conditions']);
    final canUse =
        PreviewQuantResearchTransport.enabled && _eligible && _active;
    Widget action(String key, String label, IconData icon, VoidCallback? run) =>
        PreviewAction(
            key: Key(key),
            label: label,
            onPressed: run,
            size: 48,
            showLabel: true,
            icon: icon);
    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
          title: l('جلسة الوكلاء', 'Agent research'),
          actions: [
            action('quant-agent-back', l('رجوع', 'Back'), Icons.arrow_back,
                () => Navigator.of(context).pop()),
          ],
        ),
        Expanded(
            child: ListView(
          key: const Key('quant-agent-scroll'),
          padding: const EdgeInsets.all(16),
          children: [
            WorkbenchSurface(
                highlight: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PreviewHeading(
                        title: widget.script.title,
                        subtitle: '${widget.symbol} · ${widget.interval}'),
                    WorkbenchUtcStamp(
                        widget.window.start.toUtc().toIso8601String()),
                    WorkbenchUtcStamp(
                        widget.window.end.toUtc().toIso8601String()),
                    const SizedBox(height: 8),
                    Text(l(
                        'بحث محلي حتمي. لا يستخدم نموذجًا لغويًا ولا يمنح إذنًا بالتنفيذ.',
                        'Deterministic local research. No language model or execution authority.')),
                    if (_job?['data_classification'] == 'synthetic_test')
                      Text(l('أرشيف اختبار اصطناعي', 'Synthetic test archive')),
                    Text('${state(_job?['state'])} · ${stage(_job?['stage'])}',
                        key: const Key('quant-agent-state')),
                    if (_running) const LinearProgressIndicator(),
                    if (!canUse)
                      Text(!_eligible
                          ? l('يتطلب نطاقًا محفوظًا ومعاملات Pine الافتراضية.',
                              'Requires a saved scope and default Pine inputs.')
                          : l('عامل البحث الأصلي غير مؤهّل لهذا الجهاز.',
                              'Native research worker is not qualified on this device.')),
                    if (_warning != null || _job?['error'] != null)
                      Text(
                          l('تعذّر إكمال هذه المرحلة. لا تُعرض نتيجة غير مؤكّدة.',
                              'This stage could not finish. No unverified result is shown.'),
                          key: const Key('quant-agent-error')),
                    if (canUse)
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        if (_job == null && widget.savedIntent == null)
                          action(
                              'quant-agent-start',
                              l('شغّل البحث', 'Run research'),
                              Icons.play_arrow,
                              _busy
                                  ? null
                                  : () => unawaited(_request('start'))),
                        if (_running)
                          action(
                              'quant-agent-pause',
                              l('أوقف مؤقتًا', 'Pause'),
                              Icons.pause,
                              _busy
                                  ? null
                                  : () => unawaited(_request('pause'))),
                        if (_job?['state'] == 'paused')
                          action(
                              'quant-agent-resume',
                              l('استأنف', 'Resume'),
                              Icons.play_arrow,
                              _busy
                                  ? null
                                  : () => unawaited(_request('resume'))),
                        action(
                            'quant-agent-reopen',
                            l('أعد قراءة السجل', 'Reload saved report'),
                            Icons.folder_open,
                            _busy
                                ? null
                                : () => unawaited(
                                    _request(_id == null ? 'list' : 'read'))),
                      ]),
                  ],
                )),
            const SizedBox(height: 12),
            Preview34QuantSessionReview(
              roles: roles,
              contextReceipt: _map(session?['context']),
              backtest: pine,
            ),
            const SizedBox(height: 12),
            PreviewHeading(
                title: l('نتائج الأدوار والأدلة', 'Roles and evidence'),
                subtitle: '${roles.length}/10'),
            for (final alias in _roles)
              PreviewRow(
                key: ValueKey('quant-agent-role-$alias'),
                title:
                    '${alias.toUpperCase()} · ${state(roles[alias]?['status'])}',
                subtitle: (roles[alias]?['reason_codes'] as List? ?? const [])
                    .take(4)
                    .map(reason)
                    .join(' '),
                onTap: roles[alias] == null
                    ? null
                    : () {
                        final role = roles[alias]!;
                        final evidence =
                            (role['evidence_sha256'] as List? ?? const [])
                                .whereType<String>()
                                .where(_digest.hasMatch)
                                .take(8);
                        final links = _map(role['consumed'])
                                ?.keys
                                .where(_roles.contains) ??
                            const <String>[];
                        unawaited(showPreviewPanel<void>(
                            context,
                            alias.toUpperCase(),
                            Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(state(role['status'])),
                                  for (final code
                                      in (role['reason_codes'] as List? ??
                                              const [])
                                          .take(6))
                                    Text(reason(code)),
                                  if (links.isNotEmpty)
                                    Text(l('يعتمد على: ', 'Depends on: ') +
                                        links.join(', ').toUpperCase()),
                                  if (evidence.isNotEmpty)
                                    Text(l('مراجع الأدلة المحلية',
                                        'Local evidence references')),
                                  for (final hash in evidence)
                                    SelectableText(hash,
                                        textDirection: TextDirection.ltr),
                                ]),
                            fitContent: true));
                      },
              ),
            if (pine != null) ...[
              const SizedBox(height: 12),
              WorkbenchSurface(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PreviewHeading(
                      title: l('اختبار الاستراتيجية المختارة',
                          'Selected strategy backtest')),
                  PreviewRow(
                    key: const Key('quant-agent-pine-result'),
                    title: l('صفقات مغلقة: ${pine['closed_trades']}',
                        'Closed trades: ${pine['closed_trades']}'),
                    subtitle: l(
                        'شموع: ${pine['bars']} · صافي: ${pine['final_net_profit']}',
                        'Candles: ${pine['bars']} · Net: ${pine['final_net_profit']}'),
                  ),
                ],
              )),
            ],
            if (_map(session?['context'])?['experiment_sha256']
                case final String experiment
                when _job?['state'] == 'complete' &&
                    _id != null &&
                    _digest.hasMatch(experiment)) ...[
              const SizedBox(height: 12),
              Preview34QuantCashComparison(
                experiment: experiment,
                job: _id!,
                call: (op, args) {
                  final client = _client;
                  if (!_active || client == null) {
                    return Future.error(
                        const PreviewQuantResearchError('unavailable'));
                  }
                  return client.request(op, {...args, 'intent': _id});
                },
              ),
            ],
            if (forward != null && forward.isNotEmpty) ...[
              const SizedBox(height: 12),
              PreviewHeading(
                  key: const Key('quant-agent-analytics'),
                  title: l('مقارنة سياسات البحث', 'Research policy comparison'),
                  subtitle: l(
                      'محرك Pine واحد · بيانات تطوير · ليست الاستراتيجية المختارة',
                      'One Pine engine · Development data · Not the selected strategy')),
              if (terms != null)
                PreviewRow(
                  title: l('شروط موحّدة للمقارنة فقط',
                      'Shared comparison terms only'),
                  subtitle: l(
                      'عمولة التعبئة: ${terms['commission_pct_per_fill']}% · الانزلاق: ${terms['slippage_ticks']} تكة',
                      'Commission per fill: ${terms['commission_pct_per_fill']}% · Slippage: ${terms['slippage_ticks']} ticks'),
                ),
              for (final item in forward.take(3))
                if (_map(item) case final metrics?)
                  PreviewRow(
                      title: switch (metrics['arm']) {
                        'zero' => l('خط أساس', 'Baseline'),
                        'single' => l('سياسة واحدة', 'Single policy'),
                        _ => l('سياسات متعددة', 'Multiple policies'),
                      },
                      subtitle: metrics['window'] == null
                          ? l('امتنعت السياسة عن اختيار استراتيجية.',
                              'Policy abstained; no strategy selected.')
                          : l('صافي المحاكاة: ${metrics['net_profit']} · الصفقات: ${metrics['closed_trades']}',
                              'Simulated net: ${metrics['net_profit']} · Closed trades: ${metrics['closed_trades']}')),
              Text(l(
                  'لم تُشغّل QuantStats أو VectorBT أو Freqtrade في هذا المسار.',
                  'QuantStats, VectorBT and Freqtrade did not run in this journey.')),
            ],
          ],
        )),
      ])),
    );
  }
}
