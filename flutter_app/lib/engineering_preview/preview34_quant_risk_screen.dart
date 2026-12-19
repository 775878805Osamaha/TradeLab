import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_risk_receipt.dart';
import 'preview34_ui.dart';

class QuantRiskScreen extends StatefulWidget {
  const QuantRiskScreen(
      {super.key, required this.backtest, required this.storage});
  final QuantIntentReceipt backtest;
  final FlutterSecureStorage storage;
  static const storageKey = 'tradelab-quant-risk-review-v1';

  @override
  State<QuantRiskScreen> createState() => _QuantRiskState();
}

class _QuantRiskState extends State<QuantRiskScreen> {
  final input = TextEditingController();
  QuantRiskReceipt? receipt;
  bool busy = true;
  bool unavailable = false;
  bool error = false;
  bool diagnosticsOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    QuantRiskReceipt? loaded;
    bool hidden = false;
    try {
      final wire = await widget.storage.read(key: QuantRiskScreen.storageKey);
      if (wire != null) loaded = QuantRiskReceipt.parse(wire, widget.backtest);
    } on Object {
      hidden = true;
    }
    if (!mounted) return;
    setState(() {
      receipt = loaded;
      unavailable = hidden;
      busy = false;
    });
  }

  Future<void> save() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified = QuantRiskReceipt.parse(input.text, widget.backtest);
      await widget.storage
          .write(key: QuantRiskScreen.storageKey, value: verified.envelope);
      if (!mounted) return;
      input.clear();
      setState(() {
        receipt = verified;
        unavailable = false;
        diagnosticsOpen = false;
      });
    } on Object {
      if (mounted) setState(() => error = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final current = receipt;
    return Scaffold(
      appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: Navigator.canPop(context)
              ? const WorkbenchBackButton(key: Key('quant-risk-back'))
              : null,
          title: Text(l('مراجعة المخاطر البحثية', 'Research risk review'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l('بحث فقط؛ لا اعتماد ولا إذن تداول. البصمة لا تثبت هوية المصدر.',
            'Research only; no approval or trading permission. A checksum does not authenticate the source.')),
        if (unavailable)
          Text(l('لا يمكن عرض الإيصال المخزّن لهذا الاختبار.',
              'The saved receipt cannot be shown for this backtest.')),
        if (busy && current == null)
          Semantics(
            liveRegion: true,
            child: Text(
                l('جارٍ قراءة مراجعة المخاطر…', 'Reading local risk review…')),
          ),
        if (!busy && !unavailable && current == null)
          Text(l('لا توجد مراجعة محفوظة لهذا الاختبار.',
              'No saved risk review for this backtest.')),
        if (current != null) ...[
          const SizedBox(height: WorkbenchSpace.gap),
          WorkbenchSurface(
            highlight: true,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PreviewHeading(
                  title: l('أسباب عدم الاعتماد', 'Why it was not approved'),
                  key: const Key('quant-risk-reasons')),
              Text(l('لم يُجرَ تحقق مستقل.',
                  'No independent validation was performed.')),
              if (current.closedTrades == null)
                Text(l('لا يوجد اختبار مكتمل.', 'No completed backtest.'))
              else ...[
                Text(l(
                    'الصفقات المغلقة: ${current.closedTrades} · الحد الأدنى: ${current.minimumTrades}',
                    'Closed trades: ${current.closedTrades} · Minimum: ${current.minimumTrades}')),
                if (current.reasons.contains('insufficient_trades'))
                  Text(l('عدد الصفقات أقل من الحد الأدنى.',
                      'Closed trades are below the minimum.')),
              ],
            ]),
          ),
          const Divider(),
          Text(l('لم تُقيّم في هذا الإيصال', 'Not assessed in this receipt')),
          Text(l(
              'نسبة العائد، نسبة التراجع، معامل الربح، عدد صفقات الشهر وحدود مخاطر التنفيذ.',
              'Return and drawdown fractions, profit factor, monthly trade count, and execution risk limits.')),
        ],
        const SizedBox(height: WorkbenchSpace.gap),
        PreviewAction(
          key: const Key('quant-risk-diagnostics'),
          label: l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
          icon: Icons.expand_more,
          showLabel: true,
          selected: diagnosticsOpen,
          onPressed: busy
              ? null
              : () => setState(() {
                    if (diagnosticsOpen) FocusScope.of(context).unfocus();
                    diagnosticsOpen = !diagnosticsOpen;
                  }),
        ),
        if (diagnosticsOpen) ...[
          TextField(
              controller: input,
              enabled: !busy,
              minLines: 2,
              maxLines: 4,
              key: const Key('quant-risk-paste'),
              textDirection: TextDirection.ltr,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: QuantRiskReceipt.maxBytes,
              decoration: InputDecoration(
                  labelText: l('ألصق إيصال المخاطر', 'Paste risk receipt'))),
          if (error)
            Semantics(
              liveRegion: true,
              child: Text(
                l('إيصال غير مطابق أو تعذّر حفظه.',
                    'Receipt did not match or could not be saved.'),
                key: const Key('quant-risk-error'),
              ),
            ),
          OutlinedButton(
              key: const Key('quant-risk-save'),
              onPressed: busy ? null : save,
              child: Text(l('تحقق من التطابق واحفظ', 'Check match and save'))),
        ],
      ]),
    );
  }
}
