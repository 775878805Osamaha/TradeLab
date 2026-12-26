import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_research_transport.dart';
import 'preview34_ui.dart';
import 'preview_deep_backtest.dart';

typedef PreviewCashCall = Future<Map<String, dynamic>> Function(
  String operation,
  Map<String, Object?> parameters,
);

/// A separate research-only model. Opening an old comparison does not
/// silently adopt new execution semantics or create an order intent.
class Preview34QuantCashComparison extends StatefulWidget {
  const Preview34QuantCashComparison({
    super.key,
    required this.call,
    required this.experiment,
    required this.job,
  });

  final PreviewCashCall call;
  final String experiment, job;

  @override
  State<Preview34QuantCashComparison> createState() => _CashState();
}

// Preserve the sign order across Arabic and English; the ledger stores the
// exact decimal independently from the concise monetary summary.
String _money(Object? value) {
  final number = double.tryParse('$value');
  if (number == null || !number.isFinite) return '–';
  return '\u2066${number.toStringAsFixed(2)}\u2069';
}

const _authority = [
  'qualification',
  'holdout_read',
  'risk_approval',
  'paper_eligible',
  'execution_allowed',
  'live_order_authority',
];

/// Copies a completed owner-local research result, never an execution ticket.
/// The checksum covers the exported UTF-8 payload, not its source authenticity.
String previewCashReportExport(
  Map<String, dynamic> response, {
  required String experiment,
  required String job,
}) {
  final report = response['cash_comparison'];
  final digest = RegExp(r'^[a-f0-9]{64}$');
  bool isDigest(Object? value) =>
      value is String && value.length == 64 && digest.hasMatch(value);
  if (!isDigest(experiment) ||
      response['intent'] != job ||
      response['state'] != 'complete' ||
      response['error'] != null ||
      _authority.any((key) => response[key] != false) ||
      report is! Map<String, dynamic> ||
      report['schema'] != 'tradelab.quant.desk-cash-spot.v2' ||
      report['scope'] != 'owner_local_development_comparison_only' ||
      report['experiment_sha256'] != experiment ||
      _authority.any((key) => report[key] != false) ||
      const [
        'development_data_sha256',
        'pine_engine_sha256',
        'signal_sha256',
        'cash_model_sha256',
        'terms_sha256',
      ].any((key) => !isDigest(report[key]))) {
    throw const FormatException('Invalid completed research report');
  }
  final forward = report['forward'];
  if (forward is! List || forward.length != 3) {
    throw const FormatException('Invalid comparison arms');
  }
  final arms = <String>{};
  for (final row in forward) {
    if (row is! Map<String, dynamic> ||
        row['arm'] is! String ||
        !const ['zero', 'single', 'multi'].contains(row['arm']) ||
        !arms.add(row['arm'] as String) ||
        !const ['simulated', 'abstained'].contains(row['status']) ||
        !isDigest(row['ledger_sha256'])) {
      throw const FormatException('Invalid comparison ledger reference');
    }
  }
  const fields = [
    'schema',
    'scope',
    'experiment_sha256',
    'development_data_sha256',
    'pine_engine_sha256',
    'signal_sha256',
    'cash_model_sha256',
    'terms_sha256',
    'symbol',
    'timeframe',
    'conditions',
    'train_range',
    'embargo_range',
    'forward_range',
    'training',
    'forward',
    'walk_forward',
    'cost_sensitivity_baseline',
    'walk_forward_semantics',
    'baseline_monte_carlo',
    'engines',
  ];
  final payload = jsonEncode({
    for (final field in fields) field: report[field],
    for (final flag in _authority) flag: false,
  });
  final bytes = utf8.encode(payload);
  if (bytes.length > 32768) throw const FormatException('Report too large');
  return jsonEncode({
    'schema': 'tradelab.research-export.v1',
    'integrity': 'sha256_utf8_payload_not_signature',
    'payload_sha256': sha256.convert(bytes).toString(),
    'payload_utf8': payload,
  });
}

class _CashState extends State<Preview34QuantCashComparison> {
  String _status = 'not_started';
  bool _busy = false, _needsRead = true;
  String? _problem;
  Timer? _poll;
  bool _exporting = false;

  Future<void> _export() async {
    if (!mounted ||
        _exporting ||
        _busy ||
        _needsRead ||
        _problem != null ||
        _status != 'complete') {
      return;
    }
    setState(() => _exporting = true);
    var copied = false;
    final job = widget.job, experiment = widget.experiment;
    try {
      final response = await widget.call('cash_read', const {});
      if (!mounted || widget.job != job || widget.experiment != experiment) {
        return;
      }
      final payload = previewCashReportExport(
        response,
        experiment: experiment,
        job: job,
      );
      await Clipboard.setData(ClipboardData(text: payload));
      copied = true;
    } on Object {
      // A failed verification must not replace the current clipboard contents.
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              copied
                  ? previewLabel(
                      context,
                      'نُسخ تقرير البحث وبصمته.',
                      'Research report and checksum copied.',
                    )
                  : previewLabel(
                      context,
                      'تعذّر نسخ تقرير البحث.',
                      'Could not copy the research report.',
                    ),
            ),
          ),
        );
      }
    }
  }

  Map<String, dynamic>? _report;
  @override
  void initState() {
    super.initState();
    unawaited(_request('cash_read'));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _request(String op) async {
    if (!mounted || _busy || _exporting) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final response = await _call(op);
      if (!mounted) return;
      final state = response['state'];
      final report = response['cash_comparison'];
      if (response['intent'] != widget.job ||
          _authority.any((key) => response[key] != false) ||
          !const [
            'not_started',
            'running',
            'paused',
            'failed',
            'complete',
          ].contains(state))
        throw const FormatException();
      if (state == 'complete' &&
          (report is! Map<String, dynamic> ||
              report['schema'] != 'tradelab.quant.desk-cash-spot.v2' ||
              report['experiment_sha256'] != widget.experiment ||
              _authority.any((k) => report[k] != false))) {
        throw const FormatException();
      }
      setState(() {
        _status = state as String;
        _needsRead = false;
        _report = state == 'complete' ? report as Map<String, dynamic> : null;
        _problem = state == 'failed' || response['error'] != null
            ? _problemCode(response['error'])
            : null;
      });
    } on PreviewQuantResearchError catch (error) {
      if (mounted) {
        setState(() {
          _problem = _problemCode(error.code);
          _needsRead = error.code != 'worker_busy';
        });
      }
    } on FormatException {
      if (mounted) {
        setState(() {
          _problem = 'unverified_result';
          _report = null;
          _needsRead = true;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _problem = 'unavailable';
          _needsRead = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_status == 'running' && _problem == null) {
          _poll = Timer(
            const Duration(milliseconds: 450),
            () => unawaited(_request('cash_read')),
          );
        }
      }
    }
  }

  // worker_busy is emitted before cash_start changes any state. Never
  // retry unknown outcomes (lost worker, timeout, malformed response).
  Future<Map<String, dynamic>> _call(String op) async {
    try {
      return await widget.call(op, const {});
    } on PreviewQuantResearchError catch (error) {
      if (op != 'cash_start' || error.code != 'worker_busy') rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) rethrow;
      return widget.call(op, const {});
    }
  }

  String _problemCode(Object? value) => switch (value) {
    'worker_busy' => 'worker_busy',
    'cash_deadline' => 'cash_deadline',
    'cash_evidence_unavailable' => 'cash_evidence_unavailable',
    'timeout' || 'worker_lost' => 'worker_lost',
    _ => 'unavailable',
  };

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final report = _report;
    final forward = report?['forward'];
    final terms = report?['conditions'];
    final folds = report?['walk_forward'];
    final monte = report?['baseline_monte_carlo'];
    return WorkbenchSurface(
      key: const Key('quant-cash-comparison'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PreviewHeading(
            title: l(
              'مقارنة Spot المقيّدة بالرصيد',
              'Cash-constrained Spot comparison',
            ),
            subtitle: l(
              'بحث تطوير فقط. لا يغيّر نتائج المقارنة السابقة.',
              'Development research only. Does not replace the previous report.',
            ),
          ),
          if (_busy || (_status == 'running' && _problem == null))
            const LinearProgressIndicator(key: Key('quant-cash-progress')),
          if (_problem case final problem?)
            Text(switch (problem) {
              'worker_busy' => l(
                'عامل البحث مشغول. أعد المحاولة.',
                'The research worker is busy. Try again.',
              ),
              'worker_lost' => l(
                'انقطع الاتصال بعامل البحث. أعد فتح جلسة البحث للتحقق من النتيجة قبل المحاولة.',
                'Connection to the worker was lost. Reopen this session to check its result before retrying.',
              ),
              'cash_deadline' => l(
                'انتهت مهلة المقارنة. يمكنك استئنافها.',
                'The comparison reached its time limit. You can resume it.',
              ),
              'cash_evidence_unavailable' => l(
                'تعذّر التحقق من أدلة المقارنة.',
                'Comparison evidence is unavailable.',
              ),
              'unverified_result' => l(
                'رُفضت نتيجة غير موثّقة.',
                'An unverified result was rejected.',
              ),
              _ => l('تعذّر إكمال المقارنة.', 'Comparison could not finish.'),
            }, key: const Key('quant-cash-problem')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_status != 'complete' && _status != 'running')
                PreviewAction(
                  key: const Key('quant-run-cash'),
                  label: _status == 'paused'
                      ? l('استأنف المقارنة', 'Resume comparison')
                      : l(
                          'شغّل المقارنة المقيّدة بالرصيد',
                          'Run cash-constrained comparison',
                        ),
                  showLabel: true,
                  icon: Icons.play_arrow,
                  size: 48,
                  onPressed: _busy || _needsRead
                      ? null
                      : () => unawaited(_request('cash_start')),
                ),
              if (_status == 'running')
                PreviewAction(
                  label: l('أوقف مؤقتًا', 'Pause'),
                  showLabel: true,
                  icon: Icons.pause,
                  onPressed: _busy || _needsRead
                      ? null
                      : () => unawaited(_request('cash_pause')),
                ),
              PreviewAction(
                key: const Key('quant-reload-cash'),
                label: l('أعد قراءة المقارنة', 'Reload comparison'),
                showLabel: true,
                icon: Icons.refresh,
                onPressed: _busy || _exporting
                    ? null
                    : () => unawaited(_request('cash_read')),
              ),
              if (_status == 'complete' && !_needsRead && _problem == null)
                PreviewAction(
                  key: const Key('quant-cash-export'),
                  label: l('نسخ تقرير البحث', 'Copy research report'),
                  showLabel: true,
                  icon: Icons.content_copy,
                  onPressed: _busy || _exporting
                      ? null
                      : () => unawaited(_export()),
                ),
            ],
          ),
          if (terms is Map<String, dynamic>)
            Text(
              l(
                'الرصيد: ${terms['initial_capital']} USDT · عمولة لكل تنفيذ: ${terms['commission_pct_per_fill']}% · دون اقتراض.',
                'Capital: ${terms['initial_capital']} USDT · Fill fee: ${terms['commission_pct_per_fill']}% · No borrowing.',
              ),
            ),
          if (forward is List)
            for (final row in forward.take(3))
              if (row is Map<String, dynamic> &&
                  const ['zero', 'single', 'multi'].contains(row['arm']))
                PreviewRow(
                  key: ValueKey('quant-cash-forward-${row['arm']}'),
                  title: switch (row['arm']) {
                    'zero' => l('خط الأساس', 'Baseline'),
                    'single' => l('سياسة واحدة', 'Single policy'),
                    _ => l('سياسات متعددة', 'Multiple policies'),
                  },
                  subtitle: row['status'] == 'abstained'
                      ? l(
                          'امتناع عن التداول، لا نتيجة تفوّق.',
                          'Policy abstained; not evidence of superiority.',
                        )
                      : l(
                          'صافي: ${_money(row['net_profit'])} · صفقات مغلقة: ${row['closed_trades']} · رسوم: ${_money(row['trading_fees'])}',
                          'Net: ${_money(row['net_profit'])} · Closed: ${row['closed_trades']} · Fees: ${_money(row['trading_fees'])}',
                        ),
                  subtitleLines: 3,
                  onTap: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => _CashLedger(
                          call: widget.call,
                          arm: row['arm'] as String,
                          experiment: widget.experiment,
                          job: widget.job,
                          metrics: row,
                        ),
                      ),
                    ),
                  ),
                ),
          if (folds is List)
            Text(
              l(
                'نوافذ تطوير مع إعادة الاختيار: ${folds.length}',
                'Development walk-forward refits: ${folds.length}',
              ),
            ),
          if (monte is Map<String, dynamic>)
            Text(
              l(
                'عينات Bootstrap لخط الأساس: ${monte['samples']}؛ ليست توقعًا.',
                'Baseline bootstrap samples: ${monte['samples']}; not a forecast.',
              ),
            ),
        ],
      ),
    );
  }
}

class _CashLedger extends StatefulWidget {
  const _CashLedger({
    required this.call,
    required this.arm,
    required this.experiment,
    required this.job,
    required this.metrics,
  });
  final PreviewCashCall call;
  final String arm, experiment, job;
  final Map<String, dynamic> metrics;
  @override
  State<_CashLedger> createState() => _CashLedgerState();
}

class _CashLedgerState extends State<_CashLedger> {
  String _kind = 'curve';
  int _offset = 0, _total = 0;
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = false, _failed = false;
  bool _checkingPerformance = false;
  String? _performanceStatus;
  Map<String, dynamic>? _performanceMetrics;

  Future<void> _checkPerformance() async {
    if (!mounted || !Platform.isLinux || _checkingPerformance) return;
    setState(() {
      _checkingPerformance = true;
      _performanceMetrics = null;
      _performanceStatus = null;
    });
    try {
      final result = await widget.call('cash_performance', {'arm': widget.arm});
      if (!mounted) return;
      final status = result['status'];
      final metrics = result['metrics'];
      if (result['host_only'] != true ||
          result['intent'] != widget.job ||
          result['experiment_sha256'] != widget.experiment ||
          result['ledger_sha256'] != widget.metrics['ledger_sha256'] ||
          result['arm'] != widget.arm ||
          _authority.any((key) => result[key] != false) ||
          !const [
            'verified',
            'mismatch',
            'unavailable',
            'abstained',
          ].contains(status)) {
        throw const FormatException();
      }
      if ((status == 'verified' || status == 'mismatch') &&
          (result['scope'] != 'same_equity_metrics_only_not_execution_parity' ||
              result['reference'] != 'QuantStats 0.0.86' ||
              result['source_sha256'] != widget.metrics['ledger_sha256'] ||
              result['bars'] != widget.metrics['bars'] ||
              metrics is! Map<String, dynamic> ||
              metrics.values.any(
                (x) => x != null && (x is! num || !x.isFinite),
              ))) {
        throw const FormatException();
      }
      setState(() {
        _performanceStatus = status as String;
        _performanceMetrics = metrics is Map<String, dynamic> ? metrics : null;
      });
    } on Object {
      if (mounted) setState(() => _performanceStatus = 'failed');
    } finally {
      if (mounted) setState(() => _checkingPerformance = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load('curve', 0));
  }

  Future<void> _load(String kind, int offset) async {
    if (!mounted || _loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await widget.call('cash_ledger', {
        'arm': widget.arm,
        'kind': kind,
        'offset': offset,
        'limit': 32,
      });
      if (!mounted) return;
      final total = result['total'], rows = result['rows'];
      if (result['scope'] != 'owner_local_development_comparison_only' ||
          (result['intent'] != widget.job ||
              result['experiment_sha256'] != widget.experiment) ||
          result['arm'] != widget.arm ||
          result['kind'] != kind ||
          result['offset'] != offset ||
          _authority.any((key) => result[key] != false) ||
          total is! int ||
          total < 0 ||
          total > 2401 ||
          rows is! List ||
          rows.length > 32 ||
          rows.any((entry) => entry is! Map<String, dynamic>)) {
        throw const FormatException();
      }
      setState(() {
        _kind = kind;
        _offset = offset;
        _total = total;
        _rows = rows.cast<Map<String, dynamic>>();
      });
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  PreviewDeepEquityPoint? _point(Map<String, dynamic> row) {
    final ms = row['close_ms'];
    final equity = double.tryParse('${row['equity']}');
    final drawdown = double.tryParse('${row['drawdown']}');
    if (ms is! int ||
        ms <= 0 ||
        ms > 253402300799999 ||
        equity == null ||
        !equity.isFinite ||
        drawdown == null ||
        !drawdown.isFinite)
      return null;
    return (openMs: ms, equity: equity, drawdown: drawdown);
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    String label(String kind) => switch (kind) {
      'curve' => l('قيمة المحفظة والتراجع', 'Equity & drawdown'),
      'fills' => l('التنفيذات', 'Fills'),
      'closed' => l('الصفقات المغلقة', 'Closed trades'),
      _ => l('الرفض', 'Rejections'),
    };
    final points = _kind == 'curve'
        ? _rows.map(_point).whereType<PreviewDeepEquityPoint>().toList()
        : const <PreviewDeepEquityPoint>[];
    final metrics = widget.metrics;
    return Scaffold(
      backgroundColor: PreviewPalette.of(context).surface,
      body: SafeArea(
        child: Column(
          children: [
            PreviewChromeBar(
              title: l('دفتر مقارنة Spot', 'Spot comparison ledger'),
              actions: [
                PreviewAction(
                  icon: Icons.arrow_back,
                  label: l('رجوع', 'Back'),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Text(
                    'Sharpe: ${metrics['sharpe'] ?? '–'} · Sortino: ${metrics['sortino'] ?? '–'}',
                  ),
                  Text(
                    'Profit Factor: ${metrics['profit_factor'] ?? '–'} · Expectancy: ${metrics['expectancy'] ?? '–'}',
                  ),
                  if (Platform.isLinux) ...[
                    PreviewAction(
                      key: const Key('quant-cash-verify-performance'),
                      label: l('تحقّق بـ QuantStats', 'Verify with QuantStats'),
                      showLabel: true,
                      icon: Icons.fact_check_outlined,
                      onPressed: _checkingPerformance
                          ? null
                          : () => unawaited(_checkPerformance()),
                    ),
                    if (_checkingPerformance) const LinearProgressIndicator(),
                    if (_performanceStatus case final state?)
                      Text(switch (state) {
                        'verified' => l(
                          'تطابقت مقاييس منحنى الرصيد فقط.',
                          'Equity-curve metrics matched; this is not execution parity.',
                        ),
                        'mismatch' => l(
                          'اختلفت بعض المقاييس؛ لم تُعرض القيم المختلف عليها.',
                          'Some metrics differ; disputed values were suppressed.',
                        ),
                        'unavailable' => l(
                          'QuantStats غير مُثبّت بالنسخة المؤهلة على المضيف.',
                          'The qualified QuantStats profile is not installed on the host.',
                        ),
                        'abstained' => l(
                          'لم تنفّذ هذه السياسة تداولًا.',
                          'This policy abstained.',
                        ),
                        _ => l(
                          'تعذّر التحقق من الدفتر.',
                          'Could not verify the ledger.',
                        ),
                      }),
                    if (_performanceMetrics case final checked?)
                      Text(
                        'Sharpe: ${_money(checked['annual_sharpe'])} · '
                        'Sortino: ${_money(checked['annual_sortino'])}',
                      ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final kind in [
                        'curve',
                        'fills',
                        'closed',
                        'rejections',
                      ])
                        PreviewAction(
                          label: label(kind),
                          showLabel: true,
                          selected: kind == _kind,
                          onPressed: _loading
                              ? null
                              : () => unawaited(_load(kind, 0)),
                        ),
                    ],
                  ),
                  if (_loading) const LinearProgressIndicator(),
                  if (_failed)
                    Text(
                      l('تعذّر قراءة هذه الصفحة.', 'Could not read this page.'),
                    ),
                  if (points.isNotEmpty)
                    PreviewDeepEquityCurve(
                      key: ValueKey('$_offset-$_total'),
                      points: points,
                    ),
                  if (_kind != 'curve')
                    for (final row in _rows)
                      PreviewRow(
                        title: switch (_kind) {
                          'fills' => '${row['side']} · ${row['price']} USDT',
                          'closed' => '${_money(row['net'])} USDT',
                          _ => l('تنفيذ مرفوض', 'Rejected fill'),
                        },
                        subtitle: switch (_kind) {
                          'fills' => l(
                            'الكمية: ${row['quantity']} · الرسوم: ${row['fee']}',
                            'Quantity: ${row['quantity']} · Fee: ${row['fee']}',
                          ),
                          'closed' => l(
                            'معرفا الدخول والخروج: ${row['entry_fill']} → ${row['exit_fill']}',
                            'Entry and exit fill IDs: ${row['entry_fill']} → ${row['exit_fill']}',
                          ),
                          _ => switch (row['reason']) {
                            'insufficient_balance' => l(
                              'الرصيد غير كافٍ.',
                              'Insufficient balance.',
                            ),
                            'below_minimum_notional' => l(
                              'القيمة أقل من الحد الأدنى.',
                              'Below minimum notional.',
                            ),
                            'end_of_window_no_next_open' => l(
                              'لا توجد شمعة تالية للتنفيذ.',
                              'No next open within the window.',
                            ),
                            _ => l('السعر غير صالح.', 'Invalid fill price.'),
                          },
                        },
                      ),
                  Text(
                    '${_total == 0 ? 0 : _offset + 1}–${_offset + _rows.length} / $_total',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      PreviewAction(
                        label: l('السابق', 'Previous'),
                        showLabel: true,
                        onPressed: _loading || _offset == 0
                            ? null
                            : () => unawaited(_load(_kind, _offset - 32)),
                      ),
                      PreviewAction(
                        label: l('التالي', 'Next'),
                        showLabel: true,
                        onPressed: _loading || _offset + 32 >= _total
                            ? null
                            : () => unawaited(_load(_kind, _offset + 32)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
