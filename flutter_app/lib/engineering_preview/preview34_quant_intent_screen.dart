import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_ui.dart';
import 'preview34_quant_risk_screen.dart';
import 'preview34_quant_scout_screen.dart';
import 'preview34_quant_forward_screen.dart';
import 'preview34_quant_role_receipt.dart';

class Preview34QuantIntentScreen extends StatefulWidget {
  const Preview34QuantIntentScreen({
    super.key,
    this.storage = const FlutterSecureStorage(),
  });

  static const storageKey = 'tradelab-quant-intent-receipt-v1';
  static const timelineKey = 'tradelab-quant-role-timeline-v1';
  final FlutterSecureStorage storage;

  @override
  State<Preview34QuantIntentScreen> createState() => _IntentState();
}

class _IntentState extends State<Preview34QuantIntentScreen> {
  final _input = TextEditingController();
  QuantIntentReceipt? _receipt;
  QuantRoleReceipt? _timeline;
  var _busy = true;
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
      'strategy_researcher' => l('باحث الاستراتيجية', 'Strategy Researcher'),
      'independent_validator' => l('المدقق المستقل', 'Independent Validator'),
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
      _ => l('تشخيص تطوير على نافذة لاحقة', 'Forward development diagnostic'),
    };
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (receipt != null && receipt.status == 'BACKTESTED')
            IconButton(
              key: const Key('quant-forward-open'),
              tooltip: l('تشخيص التطوير على نافذة لاحقة', 'Forward development diagnostic'),
              icon: const Icon(Icons.timeline),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => QuantForwardScreen(
                  backtest: receipt, storage: widget.storage,
                )),
              ),
            ),
          if (receipt != null)
            IconButton(
              key: const Key('quant-risk-open'),
              tooltip: l('مراجعة المخاطر البحثية', 'Research risk review'),
              icon: const Icon(Icons.fact_check_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => QuantRiskScreen(
                  backtest: receipt, storage: widget.storage,
                )),
              ),
            ),
        ],
        title: Text(l('إيصال الاختبار البحثي', 'Research backtest receipt')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            l(
              'تقرير تطوير Binance Spot محلي فقط. فحص البصمة يتحقق من سلامة المحتوى، ولا يثبت هوية المصدر أو تحققًا مستقلًا أو أهلية التداول.',
              'Local Binance Spot development report only. The checksum checks content integrity, not source identity, independent validation, or trading eligibility.',
            ),
          ),
          const SizedBox(height: 12),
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
            child: Text(
              receipt == null
                  ? l('تحقق واحفظ على الجهاز', 'Check and save on device')
                  : l(
                      'تحقق واستبدل الإيصال المحفوظ',
                      'Check and replace saved receipt',
                    ),
            ),
          ),
          OutlinedButton(
            key: const Key('quant-timeline-save'),
            onPressed: _busy ? null : _saveTimeline,
            child: Text(
              l('تحقق واحفظ سجل الوكلاء', 'Check and save agent timeline'),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(switch (_error) {
              'invalid' => l(
                'الإيصال غير صالح ولم يُحفظ.',
                'Invalid receipt. Nothing was saved.',
              ),
              'read' => l(
                'تعذّرت قراءة الإيصال المحفوظ.',
                'Unable to read saved receipt.',
              ),
              _ => l('تعذّر حفظ الإيصال.', 'Unable to save receipt.'),
            }, key: const Key('quant-intent-error')),
          if (receipt != null) ...[
            const Divider(),
            Text(switch (receipt.status) {
              'BACKTESTED' => l(
                'اكتمل اختبار التطوير',
                'Development backtest completed',
              ),
              'COMPILE_REJECTED' => l(
                'لم يجتز الترجمة',
                'Compilation not accepted',
              ),
              _ => l('لم يكتمل الاختبار', 'Backtest not completed'),
            }, key: const Key('quant-intent-status')),
            detail(l('بصمة التجربة', 'Experiment digest'), receipt.experiment),
            for (final error in receipt.diagnostics)
              detail(
                l('تشخيص المترجم', 'Compiler diagnostic'),
                '${error['code']} · ${error['line']}:${error['column']}',
              ),
            if (run != null) ...[
              detail(l('الشموع', 'Candles'), run['bars']!),
              detail(
                l('عمليات التنفيذ المحاكاة', 'Simulated fills'),
                run['fills']!,
              ),
              detail(
                l('الصفقات المغلقة', 'Closed trades'),
                run['closed_trades']!,
              ),
              detail(
                l('حقوق الحساب النهائية', 'Final equity'),
                run['final_equity']!,
              ),
              detail(l('صافي الربح', 'Net profit'), run['final_net_profit']!),
              detail(
                l('الربح المفتوح', 'Open profit'),
                run['final_open_profit']!,
              ),
              detail(l('أقصى تراجع', 'Maximum drawdown'), run['max_drawdown']!),
            ],
          ],
          if (timeline != null) ...[
            const Divider(),
            Text(
              l('سجل تشغيل الوكلاء المحلي', 'Local agent timeline'),
              key: const Key('quant-timeline-heading'),
            ),
            detail(
              l('بصمة تجربة السجل', 'Timeline experiment digest'),
              timeline.experiment,
            ),
            if (receipt != null && receipt.experiment != timeline.experiment)
              Text(
                l(
                  'هذا السجل يخص تجربة مختلفة عن الاختبار المعروض.',
                  'This timeline belongs to a different experiment than the backtest above.',
                ),
              ),
            if (timeline.stages.isEmpty)
              Text(l('لم تبدأ أي مرحلة.', 'No stage has started.')),
            for (final stage in timeline.stages)
              detail(
                '${role(stage.role)} · ${task(stage.task)} · ${stage.status.endsWith("REJECTED") ? l("مرفوضة", "Rejected") : l("مسجلة", "Recorded")}',
                stage.digest,
              ),
            Text(l('أدوار لم تُشغّل', 'Roles not run')),
            for (final pending in timeline.pending) Text(role(pending)),
            if (receipt != null && receipt.experiment == timeline.experiment &&
                timeline.stages.length >= 2)
              OutlinedButton(
                key: const Key('quant-scout-open'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => QuantScoutScreen(
                    backtest: receipt, timeline: timeline, storage: widget.storage,
                  )),
                ),
                child: Text(l('عرض تقرير رصد السوق', 'View Market Scout report')),
              ),
          ],
        ],
      ),
    );
  }
}
