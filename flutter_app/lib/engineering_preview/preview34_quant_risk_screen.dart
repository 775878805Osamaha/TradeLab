import '../data/secure_record_queue.dart';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_risk_receipt.dart';
import 'preview34_quant_rug_inspector.dart';
import 'preview34_quant_rug_evidence.dart';
import 'preview34_quant_whale_evidence.dart';
import 'preview34_quant_whale_inspector.dart';
import 'preview34_quant_trade_ticket.dart';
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
  String? _observed;
  bool busy = true;
  bool unavailable = false, readFailed = false;
  bool error = false;
  bool diagnosticsOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  int _epoch = 0;

  @override
  void didUpdateWidget(covariant QuantRiskScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage ||
        oldWidget.backtest.digest != widget.backtest.digest) {
      input.clear();
      receipt = null;
      _observed = null;
      diagnosticsOpen = false;
      unawaited(load());
    }
  }

  Future<void> load() async {
    final epoch = ++_epoch;
    final storage = widget.storage;
    const key = QuantRiskScreen.storageKey;
    QuantRiskReceipt? loaded;
    bool hidden = false, failed = false;
    if (!busy) setState(() => busy = true);
    try {
      final wire = await SecureRecordQueue.run(key, () => storage.read(key: key));
      if (!mounted || epoch != _epoch) return;
      _observed = wire;
      if (wire != null) {
        try {
          loaded = QuantRiskReceipt.parse(wire, widget.backtest);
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
      busy = false;
    });
  }

  Future<void> save() async {
    if (busy || readFailed || unavailable) return;
    final epoch = _epoch;
    bool active() => mounted && epoch == _epoch;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = false;
    });
    try {
      final verified = QuantRiskReceipt.parse(input.text, widget.backtest);
      try {
        await SecureRecordQueue.replace(widget.storage, QuantRiskScreen.storageKey,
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
      appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: Navigator.canPop(context)
              ? const WorkbenchBackButton(key: Key('quant-risk-back'))
              : null,
          title: Text(l('مراجعة المخاطر البحثية', 'Research risk review'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l('بحث فقط؛ لا اعتماد ولا إذن تداول. البصمة لا تثبت هوية المصدر.',
            'Research only; no approval or trading permission. A checksum does not authenticate the source.')),
        if (readFailed || unavailable)
          TextButton.icon(
              key: const Key('quant-risk-retry-read'),
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
              label: Text(l('تعذّرت قراءة المراجعة المحفوظة. أعد المحاولة.',
                  'Could not read the saved review. Retry.'))),
        if (unavailable)
          Text(l('لا يمكن عرض الإيصال المخزّن لهذا الاختبار.',
              'The saved receipt cannot be shown for this backtest.')),
        if (busy && current == null)
          Semantics(
            liveRegion: true,
            child: Text(
                l('جارٍ قراءة مراجعة المخاطر…', 'Reading local risk review…')),
          ),
        if (!busy && !readFailed && !unavailable && current == null)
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
              onPressed: busy || readFailed || unavailable ? null : save,
              child: Text(l('تحقق من التطابق واحفظ', 'Check match and save'))),
          if (current != null &&
              current.closedTrades != null &&
              widget.backtest.status == 'BACKTESTED')
            _TradeTicketInspector(
              key: ValueKey('ticket:${widget.backtest.digest}:${current.digest}'),
              backtest: widget.backtest,
              risk: current,
            ),
          _ChainReview(key: ValueKey('chain:${widget.backtest.digest}')),
        ],
      ]),
    );
  }
}


/// Mounted only while Advanced Diagnostics is open. No storage or executor.
class _TradeTicketInspector extends StatefulWidget {
  const _TradeTicketInspector({
    required super.key,
    required this.backtest,
    required this.risk,
  });
  final QuantIntentReceipt backtest;
  final QuantRiskReceipt risk;

  @override
  State<_TradeTicketInspector> createState() => _TradeTicketInspectorState();
}

class _TradeTicketInspectorState extends State<_TradeTicketInspector> {
  final _input = TextEditingController();
  final _pin = TextEditingController();
  QuantResearchTradeTicket? _ticket;
  bool _failed = false;
  Timer? _expiry;
  static int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  void _clearResult() {
    if (_ticket == null && !_failed) return;
    _expiry?.cancel();
    setState(() {
      _ticket = null;
      _failed = false;
    });
  }

  void _check() {
    FocusScope.of(context).unfocus();
    _expiry?.cancel();
    final now = _now();
    try {
      final ticket = QuantResearchTradeTicket.parse(
        _input.text,
        expectedDigest: _pin.text.trim(),
        backtest: widget.backtest,
        risk: widget.risk,
        now: now,
      );
      _input.clear();
      _pin.clear();
      setState(() {
        _ticket = ticket;
        _failed = false;
      });
      final waitMs = ticket.expiresAt * 1000 - DateTime.now().millisecondsSinceEpoch;
      if (waitMs > 0) {
        _expiry = Timer(Duration(milliseconds: waitMs), () {
          if (mounted) setState(() {});
        });
      }
    } on FormatException {
      setState(() {
        _ticket = null;
        _failed = true;
      });
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _input.dispose();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final ticket = _ticket;
    final now = _now();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      PreviewHeading(
        key: const Key('quant-ticket-heading'),
        title: l('تدقيق التذكرة البحثية', 'Research Trade Ticket audit'),
      ),
      Text(l(
          'استخدم البصمة التي احتفظت بها بشكل مستقل. التطابق لا يوثّق المصدر.',
          'Use the fingerprint you retained independently. A match does not authenticate the source.')),
      TextField(
        key: const Key('quant-ticket-pin'),
        controller: _pin,
        textDirection: TextDirection.ltr,
        autocorrect: false,
        enableSuggestions: false,
        maxLength: 64,
        onChanged: (_) => _clearResult(),
        decoration: InputDecoration(
          labelText: l('البصمة المحتفظ بها', 'Independently retained fingerprint'),
        ),
      ),
      TextField(
        key: const Key('quant-ticket-paste'),
        controller: _input,
        textDirection: TextDirection.ltr,
        autocorrect: false,
        enableSuggestions: false,
        minLines: 2,
        maxLines: 3,
        maxLength: QuantResearchTradeTicket.maxBytes,
        onChanged: (_) => _clearResult(),
        decoration: InputDecoration(
          labelText: l('ألصق التذكرة البحثية', 'Paste research ticket'),
        ),
      ),
      OutlinedButton(
        key: const Key('quant-ticket-check'),
        onPressed: _check,
        child: Text(l('تحقّق للعرض فقط', 'Verify for viewing only')),
      ),
      if (_failed || ticket != null && now < ticket.issuedAt)
        Semantics(
          liveRegion: true,
          child: Text(
            l('تعذّر مطابقة التذكرة المرفقة.', 'The supplied ticket did not match.'),
            key: const Key('quant-ticket-error'),
          ),
        ),
      if (ticket != null && now >= ticket.issuedAt)
        WorkbenchSurface(
          highlight: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              l('موقوفة للبحث فقط؛ لا إذن تنفيذ.',
                  'Blocked, research only. No execution authority.'),
              key: const Key('quant-ticket-blocked'),
            ),
            Semantics(
              liveRegion: true,
              child: Text(
                now >= ticket.expiresAt
                    ? l('انتهت النافذة البحثية؛ متاحة للتدقيق فقط.',
                        'Research window expired. Audit only.')
                    : l('النافذة البحثية لم تنتهِ؛ لا تمنح صلاحية.',
                        'Research window not expired. No authority granted.'),
                key: const Key('quant-ticket-expiry'),
              ),
            ),
            Text(l(
              'بيانات السوق والاتجاه والدخول والوقف والهدف والكمية والتكاليف غير معروفة.',
              'Market snapshot, side, entry, stop, target, quantity, and costs are unknown.',
            )),
          ]),
        ),
    ]);
  }
}

/// Diagnostic join only. A common capture is not proof of developer identity.
enum ChainReviewStatus { mismatch, veto, incomplete }

ChainReviewStatus compareChainEvidence(
    QuantRugEvidence rug, QuantWhaleEvidence whale) {
  // The common mint alone cannot identify getTokenLargestAccounts or the
  // optional getMultipleAccounts prefix. Mirror the CLI provenance checks.
  final context = switch (whale.groupStatus) {
    'not_supplied' => 'observed_same_slot_largest_token_accounts',
    'withheld_missing_requested_accounts' => 'partial_missing_requested_accounts',
    'observed_ranked_prefix' => 'observed_ranked_prefix_account_authorities',
    _ => null,
  };
  if (context == null ||
      rug.contextStatus != context ||
      rug.largestPin != whale.largestPin ||
      rug.accountsPin != whale.accountsPin ||
      rug.cluster != whale.cluster ||
      rug.source != whale.source ||
      sha256.convert(utf8.encode(rug.mint)).toString() != whale.mintDigest ||
      rug.slot != whale.slot ||
      rug.capture != whale.capture) {
    return ChainReviewStatus.mismatch;
  }
  if (rug.mintAuthority.state == RugAuthorityState.observedPresent ||
      rug.freezeAuthority.state == RugAuthorityState.observedPresent) {
    return ChainReviewStatus.veto;
  }
  return ChainReviewStatus.incomplete;
}

class _ChainReview extends StatefulWidget {
  const _ChainReview({super.key});
  @override
  State<_ChainReview> createState() => _ChainReviewState();
}

class _ChainReviewState extends State<_ChainReview> {
  QuantRugEvidence? rug;
  QuantWhaleEvidence? whale;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final r = rug, w = whale;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      QuantRugInspector(onEvidence: (value) => setState(() => rug = value)),
      QuantWhaleInspector(onEvidence: (value) => setState(() => whale = value)),
      if (r != null && w != null)
        Semantics(liveRegion: true, child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(switch (compareChainEvidence(r, w)) {
            ChainReviewStatus.mismatch => l(
              'تعذّر ربط الدليلين. راجع بصمات اللقطات وتغطية الحسابات وفترة التقييم. يبقى التنفيذ محظورًا.',
              'Cannot link evidence. Check capture fingerprints, account coverage and evaluation window. Execution blocked.'),
            ChainReviewStatus.veto => l(
              'حظر المخاطر · رُصدت صلاحية سك أو تجميد في اللقطة المشتركة. لا إذن للتنفيذ.',
              'Risk veto · Mint or freeze authority observed at the shared snapshot. No execution.'),
            ChainReviewStatus.incomplete => l(
              'اللقطة متطابقة. لا تكفي أرصدة الحسابات لإثبات حصة المطور. التنفيذ محظور.',
              'Same snapshot. Account balances cannot establish developer ownership. Execution blocked.'),
          }, key: const Key('quant-chain-review')),
        )),
    ]);
  }
}
