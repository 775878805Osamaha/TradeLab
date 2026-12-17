import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_forward_receipt.dart';
import 'preview34_ui.dart';

class QuantForwardScreen extends StatefulWidget {
  const QuantForwardScreen(
      {super.key, required this.backtest, required this.storage});
  final QuantIntentReceipt backtest;
  final FlutterSecureStorage storage;
  static const storageKey = 'tradelab-quant-forward-review-v1';

  @override
  State<QuantForwardScreen> createState() => _QuantForwardState();
}

class _QuantForwardState extends State<QuantForwardScreen> {
  final input = TextEditingController();
  QuantForwardReceipt? receipt;
  bool busy = true;
  bool unavailable = false;
  bool error = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    QuantForwardReceipt? loaded;
    bool hidden = false;
    try {
      final wire =
          await widget.storage.read(key: QuantForwardScreen.storageKey);
      if (wire != null)
        loaded = QuantForwardReceipt.parse(wire, widget.backtest);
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
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified = QuantForwardReceipt.parse(input.text, widget.backtest);
      await widget.storage
          .write(key: QuantForwardScreen.storageKey, value: verified.envelope);
      if (!mounted) return;
      input.clear();
      setState(() {
        receipt = verified;
        unavailable = false;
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
          title: Text(l('تشخيص التطوير على نافذة لاحقة',
              'Forward development diagnostic'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l('بحث فقط؛ لا اعتماد ولا إذن تداول. البصمة لا تثبت هوية المصدر.',
            'Research only; no approval or trading permission. A checksum does not authenticate the source.')),
        TextField(
            controller: input,
            enabled: !busy,
            minLines: 2,
            maxLines: 4,
            key: const Key('quant-forward-paste'),
            textDirection: TextDirection.ltr,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: QuantForwardReceipt.maxBytes,
            decoration: InputDecoration(
                labelText:
                    l('ألصق إيصال التشخيص', 'Paste diagnostic receipt'))),
        OutlinedButton(
            key: const Key('quant-forward-save'),
            onPressed: busy ? null : save,
            child: Text(l('تحقق من التطابق واحفظ', 'Check match and save'))),
        if (error)
          Text(
              l('إيصال غير مطابق أو تعذّر حفظه.',
                  'Receipt did not match or could not be saved.'),
              key: const Key('quant-forward-error')),
        if (unavailable)
          Text(l('لا يمكن عرض الإيصال المخزّن لهذا الاختبار.',
              'The saved receipt cannot be shown for this backtest.')),
        if (current != null) ...[
          const Divider(),
          Text(l('بيانات تطوير سبق إتاحتها؛ ليست عينة مستقلة.',
              'Previously available development data; not out-of-sample.')),
          Text(l('نافذة التشخيص (UTC)', 'Diagnostic window (UTC)')),
          Text(
              '${current.open.toIso8601String()} → ${current.end.toIso8601String()}',
              textDirection: TextDirection.ltr),
          if (current.bars == null)
            Text(l('رُفض التشغيل؛ لا نتائج متاحة.',
                'Run rejected; no results available.'))
          else
            Text(
                l('${current.bars} من ${current.totalBars} شمعة · ${current.fills} تنفيذًا افتراضيًا · ${current.closed} صفقة مغلقة',
                    '${current.bars} of ${current.totalBars} bars · ${current.fills} simulated fills · ${current.closed} closed trades'),
                key: const Key('quant-forward-result')),
        ],
      ]),
    );
  }
}
