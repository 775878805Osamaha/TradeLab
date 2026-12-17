import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_ui.dart';

class Preview34QuantIntentScreen extends StatefulWidget {
  const Preview34QuantIntentScreen({
    super.key,
    this.storage = const FlutterSecureStorage(),
  });

  static const storageKey = 'tradelab-quant-intent-receipt-v1';
  final FlutterSecureStorage storage;

  @override
  State<Preview34QuantIntentScreen> createState() => _IntentState();
}

class _IntentState extends State<Preview34QuantIntentScreen> {
  final _input = TextEditingController();
  QuantIntentReceipt? _receipt;
  var _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final text = await widget.storage.read(
        key: Preview34QuantIntentScreen.storageKey,
      );
      final receipt = text == null ? null : QuantIntentReceipt.parse(text);
      if (mounted)
        setState(() {
          _receipt = receipt;
          _busy = false;
        });
    } on Object {
      if (mounted)
        setState(() {
          _busy = false;
          _error = 'read';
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
    return Scaffold(
      appBar: AppBar(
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
        ],
      ),
    );
  }
}
