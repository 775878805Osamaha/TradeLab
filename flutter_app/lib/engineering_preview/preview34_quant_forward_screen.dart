import '../data/secure_record_queue.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../widgets/trade_design_system.dart';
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
  String? _observed;
  bool busy = true;
  bool unavailable = false, readFailed = false;
  bool error = false;
  bool showImport = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  int _epoch = 0;

  @override
  void didUpdateWidget(covariant QuantForwardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage ||
        oldWidget.backtest.digest != widget.backtest.digest) {
      input.clear();
      receipt = null;
      _observed = null;
      showImport = false;
      unawaited(load());
    }
  }

  Future<void> load() async {
    final epoch = ++_epoch;
    final storage = widget.storage;
    const key = QuantForwardScreen.storageKey;
    QuantForwardReceipt? loaded;
    bool hidden = false, failed = false;
    if (!busy) setState(() => busy = true);
    try {
      final wire = await SecureRecordQueue.run(key, () => storage.read(key: key));
      if (!mounted || epoch != _epoch) return;
      _observed = wire;
      if (wire != null) {
        try {
          loaded = QuantForwardReceipt.parse(wire, widget.backtest);
        } on FormatException {
          hidden = true;
        }
      }
    } on Object {
      failed = true;
    }
    if (!mounted || epoch != _epoch) return;
    setState(() {
      error = false;
      receipt = loaded;
      unavailable = hidden;
      readFailed = failed;
      showImport = false;
      busy = false;
    });
  }

  Future<void> save() async {
    if (busy || readFailed || unavailable) return;
    final epoch = _epoch;
    bool active() => mounted && epoch == _epoch;
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified = QuantForwardReceipt.parse(input.text, widget.backtest);
      try {
        await SecureRecordQueue.replace(widget.storage, QuantForwardScreen.storageKey,
            _observed, verified.envelope, active);
        if (!active()) return;
        _observed = verified.envelope;
      } on Object {
        if (active()) setState(() => readFailed = true);
        rethrow;
      }
      if (!mounted) return;
      input.clear();
      setState(() {
        receipt = verified;
        unavailable = false;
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
    final palette = PreviewPalette.of(context);
    Widget note(String label, {Key? key}) => Semantics(
          liveRegion: true,
          child: Text(label, key: key, style: TextStyle(color: palette.muted)),
        );
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: Navigator.canPop(context)
            ? const WorkbenchBackButton(key: Key('quant-forward-back'))
            : null,
        title: Text(l(
            'تشخيص التطوير على نافذة لاحقة', 'Forward development diagnostic')),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (current != null)
          DecoratedBox(
            key: const Key('quant-forward-saved-card'),
            decoration: BoxDecoration(
              color: palette.layer,
              border: Border.all(color: palette.line),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l('النتيجة المحفوظة', 'Saved diagnostic'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Text(l('بيانات تطوير سبق إتاحتها؛ ليست عينة مستقلة.',
                      'Previously available development data; not out-of-sample.')),
                  const SizedBox(height: 12),
                  Text(l('نافذة التشخيص (UTC)', 'Diagnostic window (UTC)')),
                  Text(l('البداية', 'Start')),
                  Text(current.open.toIso8601String(),
                      key: const Key('quant-forward-start-utc'),
                      textDirection: TextDirection.ltr),
                  const SizedBox(height: 4),
                  Text(l('النهاية', 'End')),
                  Text(current.end.toIso8601String(),
                      key: const Key('quant-forward-end-utc'),
                      textDirection: TextDirection.ltr),
                  const SizedBox(height: 12),
                  if (current.bars == null)
                    Text(l('رُفض التشغيل؛ لا نتائج متاحة.',
                        'Run rejected; no results available.'))
                  else
                    Text(
                      l('${current.bars} من ${current.totalBars} شمعة · ${current.fills} تنفيذًا افتراضيًا · ${current.closed} صفقة مغلقة',
                          '${current.bars} of ${current.totalBars} bars · ${current.fills} simulated fills · ${current.closed} closed trades'),
                      key: const Key('quant-forward-result'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),
          ),
        if (busy && current == null)
          note(l('جارٍ التحقق من الإيصال المحلي…', 'Checking local receipt…')),
        if (readFailed || unavailable)
          TextButton.icon(
            key: const Key('quant-forward-retry-read'),
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
            label: Text(l('تعذّرت قراءة التشخيص المحفوظ. أعد المحاولة.',
                'Could not read the saved diagnostic. Retry.')),
          ),
        if (unavailable)
          note(l('لا يمكن عرض الإيصال المخزّن لهذا الاختبار.',
              'The saved receipt cannot be shown for this backtest.')),
        if (!busy && current == null && !unavailable && !readFailed)
          note(l('لا يوجد تشخيص محفوظ لهذا الاختبار.',
              'No saved diagnostic for this backtest.')),
        const SizedBox(height: 12),
        note(l('بحث فقط؛ لا اعتماد ولا إذن تداول. البصمة لا تثبت هوية المصدر.',
            'Research only; no approval or trading permission. A checksum does not authenticate the source.')),
        const SizedBox(height: 8),
        PreviewAction(
          key: const Key('quant-forward-advanced-import'),
          label: l('التشخيص المتقدم والتدقيق', 'Advanced Diagnostics & Audit'),
          selected: showImport,
          showLabel: true,
          onPressed: busy
              ? null
              : () => setState(() {
                    if (showImport) FocusScope.of(context).unfocus();
                    showImport = !showImport;
                  }),
        ),
        if (showImport) ...[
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
              labelText: l('ألصق إيصال التشخيص', 'Paste diagnostic receipt'),
            ),
          ),
          if (error)
            note(l('إيصال غير مطابق أو تعذّر حفظه.',
                'Receipt did not match or could not be saved.'),
                key: const Key('quant-forward-error')),
          OutlinedButton(
            key: const Key('quant-forward-save'),
            onPressed: busy || readFailed || unavailable ? null : save,
            child: Text(l('تحقق من التطابق واحفظ', 'Check match and save')),
          ),
        ],
      ]),
    );
  }
}
