import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_scout_receipt.dart';
import 'preview34_ui.dart';
import 'preview34_quant_role_receipt.dart';

class QuantScoutScreen extends StatefulWidget {
  const QuantScoutScreen(
      {super.key,
      required this.backtest,
      required this.timeline,
      required this.storage});
  final QuantIntentReceipt backtest;
  final QuantRoleReceipt timeline;
  final FlutterSecureStorage storage;
  static const storageKey = 'tradelab-quant-scout-review-v1';

  @override
  State<QuantScoutScreen> createState() => _QuantScoutState();
}

class _QuantScoutState extends State<QuantScoutScreen> {
  final input = TextEditingController();
  QuantScoutReceipt? receipt;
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
    QuantScoutReceipt? loaded;
    bool hidden = false;
    try {
      final wire = await widget.storage.read(key: QuantScoutScreen.storageKey);
      if (wire != null)
        loaded =
            QuantScoutReceipt.parse(wire, widget.backtest, widget.timeline);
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
    if (busy || unavailable) return;
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified =
          QuantScoutReceipt.parse(input.text, widget.backtest, widget.timeline);
      // One bounded slot. Recheck immediately before saving so a receipt
      // belonging to a different witness cannot be silently overwritten.
      final previous =
          await widget.storage.read(key: QuantScoutScreen.storageKey);
      if (previous != null) {
        QuantScoutReceipt.parse(previous, widget.backtest, widget.timeline);
      }
      await widget.storage
          .write(key: QuantScoutScreen.storageKey, value: verified.envelope);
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
      appBar: AppBar(title: Text(l('تقرير رصد السوق', 'Market Scout report'))),
      body: ListView(
          key: const Key('quant-scout-scroll'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(l(
                'بحث فقط؛ لا اعتماد ولا إذن تداول. البصمة لا تثبت هوية المصدر.',
                'Research only; no approval or trading permission. A checksum does not authenticate the source.')),
            if (error)
              Text(
                  l('إيصال غير مطابق أو تعذّر حفظه.',
                      'Receipt did not match or could not be saved.'),
                  key: const Key('quant-scout-error')),
            if (unavailable)
              Text(l('الإيصال المخزّن غير مطابق؛ لم يُستبدل.',
                  'The saved receipt did not match and was not replaced.')),
            if (busy && current == null)
              Semantics(
                  liveRegion: true,
                  child:
                      Text(l('جارٍ قراءة التقرير…', 'Reading local report…'))),
            if (!busy && !unavailable && current == null)
              Text(l('لا يوجد تقرير محفوظ لهذه التجربة.',
                  'No saved report for this experiment.')),
            if (current != null) ...[
              const SizedBox(height: WorkbenchSpace.gap),
              WorkbenchSurface(
                highlight: true,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PreviewHeading(title: l('نافذة البيانات', 'Data window')),
                      SelectableText(
                          '${current.symbol} · ${current.frame} · Binance Spot',
                          textDirection: TextDirection.ltr),
                      Text(l('آخر 256 شمعة مغلقة من بيانات التطوير',
                          'Last 256 closed bars from development data')),
                      SelectableText('${current.open} → ${current.close}',
                          textDirection: TextDirection.ltr),
                      Text(l('نهاية الفترة غير مشمولة · التوقيت UTC',
                          'End exclusive · UTC')),
                    ]),
              ),
              for (final item in [
                (
                  'mean_log_return_bps',
                  'متوسط العائد اللوغاريتمي (نقطة أساس)',
                  'Mean log return (bps)'
                ),
                (
                  'population_log_return_volatility_bps',
                  'تذبذب العائد اللوغاريتمي (نقطة أساس)',
                  'Population log-return volatility (bps)'
                ),
                (
                  'atr14_simple_price_units',
                  'متوسط المدى الحقيقي البسيط لـ14 شمعة (وحدة السعر)',
                  '14-bar simple ATR (price units)'
                ),
                (
                  'relative_volume_previous_20',
                  'الحجم مقابل متوسط الشموع الـ20 السابقة',
                  'Volume versus prior 20-bar average'
                ),
              ])
                ListTile(
                    title: Text(l(item.$2, item.$3)),
                    subtitle: Text(
                        current.metrics[item.$1]?.toStringAsPrecision(6) ??
                            l('غير متاح', 'Unavailable'))),
              Text(l('لا تتوفر بيانات تدفق الأوامر في هذا التقرير.',
                  'Order flow is not available in this report.')),
            ],
            const SizedBox(height: WorkbenchSpace.gap),
            PreviewAction(
              key: const Key('quant-scout-diagnostics'),
              label:
                  l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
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
                  enabled: !busy && !unavailable,
                  minLines: 2,
                  maxLines: 4,
                  key: const Key('quant-scout-paste'),
                  textDirection: TextDirection.ltr,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: QuantScoutReceipt.maxBytes,
                  decoration: InputDecoration(
                      labelText: l('ألصق تقرير رصد السوق المصدّر',
                          'Paste exported Market Scout report'))),
              OutlinedButton(
                  key: const Key('quant-scout-save'),
                  onPressed: busy || unavailable ? null : save,
                  child:
                      Text(l('تحقق من التطابق واحفظ', 'Check match and save'))),
            ],
          ]),
    );
  }
}
