import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/secure_record_queue.dart';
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
  String? _observed;
  int _epoch = 0;
  bool busy = true;
  bool unavailable = false;
  bool error = false;
  bool diagnosticsOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant QuantScoutScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage ||
        oldWidget.backtest != widget.backtest ||
        oldWidget.timeline != widget.timeline) {
      input.clear();
      receipt = null;
      diagnosticsOpen = false;
      unawaited(load());
    }
  }

  Future<void> load() async {
    final epoch = ++_epoch;
    final storage = widget.storage;
    const key = QuantScoutScreen.storageKey;
    setState(() {
      busy = true;
      error = false;
    });
    QuantScoutReceipt? loaded;
    bool hidden = false;
    try {
      final wire = await SecureRecordQueue.run(key, () => storage.read(key: key));
      if (!mounted || epoch != _epoch) return;
      _observed = wire;
      if (wire != null)
        loaded =
            QuantScoutReceipt.parse(wire, widget.backtest, widget.timeline);
    } on Object {
      hidden = true;
    }
    if (!mounted || epoch != _epoch) return;
    setState(() {
      receipt = loaded;
      unavailable = hidden;
      busy = false;
    });
  }

  Future<void> save() async {
    if (busy || unavailable) return;
    final epoch = _epoch;
    bool active() => mounted && epoch == _epoch;
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified =
          QuantScoutReceipt.parse(input.text, widget.backtest, widget.timeline);
      // Only an exact, previously validated witness can be replaced.
      await SecureRecordQueue.replace(widget.storage, QuantScoutScreen.storageKey,
          _observed, verified.envelope, active);
      if (!active()) return;
      _observed = verified.envelope;
      input.clear();
      setState(() {
        receipt = verified;
        unavailable = false;
        diagnosticsOpen = false;
      });
    } on Object {
      if (active()) setState(() => error = true);
    } finally {
      if (active()) setState(() => busy = false);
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
            if (unavailable || error)
              TextButton(
                key: const Key('quant-scout-retry'),
                onPressed: busy ? null : load,
                child: Text(l('إعادة قراءة التقرير', 'Reload report')),
              ),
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
