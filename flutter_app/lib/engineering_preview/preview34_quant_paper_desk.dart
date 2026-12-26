import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../paper/paper_desk_execution.dart';
import '../paper/paper_ledger.dart';
import '../paper/paper_trade_service.dart';
import '../widgets/trade_design_system.dart';
import 'preview34_ui.dart';
import 'preview34_model_evidence.dart';

/// Local paper-only route. The service owns quotes, risk, and the durable
/// ticket lifecycle; this widget never approves or calculates a fill.
class Preview34QuantPaperDesk extends StatefulWidget {
  const Preview34QuantPaperDesk({
    super.key,
    required this.service,
    this.initialCode,
    required this.current,
  });

  final String? initialCode;
  final PaperTradeService service;
  final bool Function() current;

  @override
  State<Preview34QuantPaperDesk> createState() =>
      _Preview34QuantPaperDeskState();
}

class _Preview34QuantPaperDeskState extends State<Preview34QuantPaperDesk>
    with WidgetsBindingObserver {
  static final _symbols = tradeSymbols
      .where((symbol) => deskPaperSymbols.contains(symbol.code))
      .toList(growable: false);
  final _units = TextEditingController();
  final _stop = TextEditingController();
  final _target = TextEditingController();
  late TradeSymbol _symbol = _symbols.firstWhere(
      (s) => s.code == widget.initialCode, orElse: () => _symbols.first);
  bool _busy = false, _fundingOpen = false, _halting = false;
  bool _portfolioOpen = false, _reductionOpen = false;
  final _pendingReductions = <String, ({String id, double amount})>{};
  DeskPartialExit? _lastReduction;
  bool _breakEvenOpen = false;
  int _confirmationEpoch = 0;
  bool _suspended = false, _refreshOnResume = false;
  double? _lastBreakEven;
  int _haltRevision = 0;
  double? _funded;
  bool? _halted;
  bool _invalid = false;
  bool _unavailable = false;
  DeskPreparedTrade? _prepared;
  bool _reviewCleared = false;
  DeskPaperDecision? _last;
  static const _historyPageSize = 50;
  List<DeskPaperDecision>? _history;
  bool _historyHasOlder = false, _historyIsLatest = true;

  bool get _current => mounted && !_suspended && widget.current();
  bool _currentAt(int epoch) => _current && epoch == _confirmationEpoch;
  bool get _canPlan => !_busy && !_halting && _halted == false && _current;
  bool _matchesReview(DeskPreparedTrade review) =>
      identical(_prepared, review) &&
      review.decision.symbol == _symbol.code &&
      _last?.id == review.decision.id &&
      _last?.state == DeskPaperState.reviewed;

  void _clearReview() {
    final pending = _prepared;
    if (pending == null) return;
    if (_last?.id == pending.decision.id &&
        _last?.state == DeskPaperState.reviewed) _last = null;
    _prepared = null;
    _reviewCleared = true;
  }

  String _l(String ar, String en) => previewLabel(context, ar, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state != AppLifecycleState.resumed) {
      if (_suspended) return;
      _confirmationEpoch++;
      setState(() {
        _suspended = true;
        _refreshOnResume = true;
        _clearReview();
        _lastReduction = null;
        _halted = null; // Reload durable risk status before enabling entries.
      });
      return;
    }
    if (!_suspended) return;
    setState(() => _suspended = false);
    // Let the owning shell observe resume before checking its route guard.
    scheduleMicrotask(_resumeJournal);
  }

  void _resumeJournal() {
    if (!_refreshOnResume || !_current || _busy || _halting) return;
    _refreshOnResume = false;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _units.dispose();
    _stop.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _read({DeskHistoryCursor? before, DeskPreparedTrade? review}) async {
    final scope = _haltRevision;
    final epoch = _confirmationEpoch;
    final halted = await widget.service.deskHalted();
    if (!_currentAt(epoch)) return;
    final rows = await widget.service.deskHistory(
      before: before,
      limit: _historyPageSize + 1,
    );
    if (!_currentAt(epoch)) return;
    setState(() {
      if (scope == _haltRevision && !_halting) _halted = halted;
      final activeDecision = _last;
      final currentDecision = activeDecision == null
          ? null
          : rows.where((item) => item.id == activeDecision.id).firstOrNull;
      if (currentDecision != null) _last = currentDecision;
      _history = List.unmodifiable(rows.take(_historyPageSize));
      _historyHasOlder = rows.length > _historyPageSize;
      _historyIsLatest = before == null;
      // Only the read accompanying this particular review may preserve its
      // confirmation. A journal refresh or another position's stop check
      // cannot establish that the prior entry still represents this view.
      if (halted || scope != _haltRevision || review == null ||
          currentDecision == null || !_matchesReview(review)) {
        _clearReview();
      }
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    if (!_current || _busy) return;
    final epoch = _confirmationEpoch;
    setState(() {
      _busy = true;
      _unavailable = false;
    });
    try {
      await job();
    } on Object {
      if (_currentAt(epoch))
        setState(() {
          _prepared = null;
          _halted = null; // Unknown status, not a license to trade.
          _unavailable = true;
        });
    } finally {
      if (mounted) setState(() => _busy = false);
      _resumeJournal();
    }
  }

  Future<void> _refresh() => _run(() => _read());

  Future<void> _olderHistory() async {
    final history = _history;
    if (history == null || history.isEmpty || !_historyHasOlder) return;
    final last = history.last;
    await _run(() => _read(before: DeskHistoryCursor(last.createdAtMs, last.id)));
  }

  void _changed() {
    _prepared = null;
    _reviewCleared = false;
    _last = null;
    _invalid = false;
  }

  double? _decimal(String original) {
    final raw = original.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹٫]'), (m) {
      final ch = m[0]!.codeUnitAt(0);
      if (ch == 0x66b) return '.';
      return (ch >= 0x6f0 ? ch - 0x6f0 : ch - 0x660).toString();
    });
    if (!RegExp(r'^(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)$').hasMatch(raw)) {
      return null;
    }
    final number = double.tryParse(raw);
    return number != null && number.isFinite && number > 0 ? number : null;
  }

  Future<void> _review() async {
    if (!_canPlan) return;
    final units = _decimal(_units.text);
    final stop = _decimal(_stop.text);
    final target = _decimal(_target.text);
    setState(_changed);
    if (units == null || stop == null || target == null) {
      setState(() => _invalid = true);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final symbol = _symbol;
    final plan = DeskPaperPlan(
      side: PaperSide.buy,
      units: units,
      stop: stop,
      target: target,
    );
    final haltRevision = _haltRevision;
    final epoch = _confirmationEpoch;
    await _run(() async {
      final prepared = await widget.service.reviewDesk(symbol, plan);
      if (!_currentAt(epoch)) return;
      setState(() {
        _last = prepared.decision;
        _prepared = haltRevision == _haltRevision &&
                !_halting &&
                prepared.decision.state == DeskPaperState.reviewed
            ? prepared
            : null;
      });
      await _read(review: prepared);
    });
  }

  Future<void> _commit(DeskPreparedTrade prepared) async {
    if (!_canPlan || !_matchesReview(prepared)) return;
    final epoch = _confirmationEpoch;
    setState(() => _prepared = null); // No replay or late double submission.
    await _run(() async {
      final decision = await widget.service.commitDesk(prepared);
      if (!_currentAt(epoch)) return;
      setState(() => _last = decision);
      await _read();
    });
  }

  Future<void> _setHalted(bool stop) async {
    if (!_current || _halting || (!stop && _busy)) return;
    final epoch = _confirmationEpoch;
    setState(() {
      _clearReview();
      _halting = true;
      _haltRevision++;
      _unavailable = false;
    });
    try {
      // A stop request does not wait for a network review to complete.
      await widget.service.setDeskHalted(stop);
      if (_currentAt(epoch)) setState(() => _halted = stop);
    } on Object {
      if (_currentAt(epoch))
        setState(() {
          _halted = null;
          _unavailable = true;
        });
    } finally {
      if (mounted) setState(() => _halting = false);
      _resumeJournal();
    }
  }

  Future<void> _reducePosition(DeskPaperDecision row) async {
    if (!_current || _busy || _reductionOpen || _unavailable) return;
    final epoch = _confirmationEpoch;
    _reductionOpen = true;
    try {
      final prior = _pendingReductions[row.id];
      final amount = await showPreviewPanel<double>(
        context,
        _l('إغلاق جزئي افتراضي', 'Simulated partial close'),
        _PaperFundingForm(
          parse: _decimal,
          reductionSymbol: row.symbol,
          retryAmount: prior?.amount,
        ),
        fitContent: true,
        waitForDismissal: true,
      );
      if (!_currentAt(epoch) || _busy || amount == null) return;
      final random = Random.secure();
      final id = prior?.id ??
          List.generate(16, (_) => random.nextInt(256)
              .toRadixString(16).padLeft(2, '0')).join();
      _pendingReductions[row.id] = (id: id, amount: amount);
      await _run(() async {
        final receipt = await widget.service.reduceDeskPosition(
          ticketId: row.id,
          operationId: id,
          quantity: amount,
          stillConfirmed: () => _currentAt(epoch),
        );
        if (!_currentAt(epoch)) return;
        _pendingReductions.remove(row.id);
        setState(() => _lastReduction = receipt);
        await _read();
      });
    } finally {
      _reductionOpen = false;
    }
  }

  Future<void> _raiseBreakEven(DeskPaperDecision row) async {
    final priorStop = row.stopPrice;
    if (!_current || _busy || _unavailable || _breakEvenOpen ||
        priorStop == null) {
      return;
    }
    final epoch = _confirmationEpoch;
    bool validVisit() => _currentAt(epoch);
    _breakEvenOpen = true;
    try {
      final confirmed = await showPreviewPanel<bool>(
        context,
        _l('رفع الوقف إلى التعادل', 'Raise stop to break-even'),
        Builder(builder: (panelContext) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_l(
                  'يُراجع أحدث سعر مؤهّل لمركز ${row.symbol} ويحسب تعادلًا يشمل الرسوم. هذا تعديل لحدّ التفعيل، وليس ضمانًا لسعر الخروج.',
                  'Review a fresh eligible quote for ${row.symbol} and include fees in break-even. This adjusts the trigger, not a guaranteed exit price.',
                )),
                const SizedBox(height: 8),
                PreviewAction(
                  key: const Key('quant-paper-break-even-confirm'),
                  icon: Icons.check,
                  label: _l('أكّد تعديل الوقف', 'Confirm stop adjustment'),
                  showLabel: true,
                  selected: true,
                  onPressed: () {
                    if (ModalRoute.of(panelContext)?.isCurrent == true) {
                      Navigator.pop(panelContext, true);
                    }
                  },
                ),
              ],
            ),
          );
        }),
        fitContent: true,
        waitForDismissal: true,
      );
      if (!validVisit() || confirmed != true || _busy || _unavailable) return;
      await _run(() async {
        setState(() => _lastBreakEven = null);
        final value = await widget.service.raiseDeskStopToBreakEven(
          ticketId: row.id,
          expectedStop: priorStop,
          stillConfirmed: validVisit,
        );
        if (!validVisit()) return;
        await _read();
        if (validVisit()) setState(() => _lastBreakEven = value);
      });
    } finally {
      _breakEvenOpen = false;
    }
  }

  Future<void> _armTrailing(DeskPaperDecision row) async {
    final priorStop = row.stopPrice;
    if (!_current || _busy || _unavailable || _breakEvenOpen ||
        priorStop == null) return;
    final epoch = _confirmationEpoch;
    bool validVisit() => _currentAt(epoch);
    _breakEvenOpen = true;
    try {
      final fraction = await showPreviewPanel<double>(
        context,
        _l('ضبط وقف متحرك افتراضي', 'Set simulated trailing stop'),
        Builder(builder: (panelContext) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_l(
                  'يتقدّم الوقف فقط عند فحص الوقف والهدف بسعر مؤهّل، ولا يتراجع. لا يوجد رصد في الخلفية ولا ضمان لسعر التنفيذ.',
                  'The stop only ratchets on a fresh quote when you check stop and target. It never loosens, does not run in the background, and does not guarantee a fill price.',
                )),
                const SizedBox(height: 8),
                for (final percent in [1, 2, 5])
                  PreviewAction(
                    key: ValueKey('quant-paper-trailing-confirm-$percent'),
                    icon: Icons.check,
                    label: _l('فعّل مسافة ${percent}٪', 'Activate ${percent}% distance'),
                    showLabel: true,
                    onPressed: () {
                      if (ModalRoute.of(panelContext)?.isCurrent == true) {
                        Navigator.pop(panelContext, percent / 100);
                      }
                    },
                  ),
              ],
            ),
          );
        }),
        fitContent: true,
        waitForDismissal: true,
      );
      if (fraction == null || !validVisit() || _busy || _unavailable) return;
      await _run(() async {
        await widget.service.armDeskTrailingStop(
          ticketId: row.id, fraction: fraction, expectedStop: priorStop,
          stillConfirmed: validVisit,
        );
        if (validVisit()) await _read();
      });
    } finally {
      _breakEvenOpen = false;
    }
  }

  Future<void> _showPortfolio() async {
    if (!_current || _portfolioOpen) return;
    _portfolioOpen = true;
    try {
      await showPreviewPanel<void>(
        context,
        _l('المحفظة الافتراضية', 'Paper portfolio'),
        _PaperPortfolioDashboard(
          load: widget.service.paperPortfolio,
          current: () => _current,
        ),
        fitContent: true,
        waitForDismissal: true,
      );
    } finally {
      _portfolioOpen = false;
    }
  }

  Future<void> _fundPaper() async {
    if (!_current || _busy || _halting || _fundingOpen) return;
    final epoch = _confirmationEpoch;
    _fundingOpen = true;
    try {
      final amount = await showPreviewPanel<double>(
        context,
        _l('إضافة رصيد افتراضي', 'Add virtual balance'),
        _PaperFundingForm(parse: _decimal),
        fitContent: true,
        waitForDismissal: true,
      );
      if (!_currentAt(epoch) || amount == null) return;
      setState(_changed);
      await _run(() async {
        final journal = widget.service.journal;
        await journal.refresh();
        if (!_currentAt(epoch) ||
            journal.error != null ||
            journal.accountKey != deskPaperAccount) {
          throw StateError('Paper journal unavailable');
        }
        await journal.add(LedgerEntry(
          id: 0,
          accountKey: deskPaperAccount,
          kind: LedgerKind.deposit,
          amount: amount,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ));
        if (_currentAt(epoch)) {
          setState(() => _funded = amount);
          await _read();
        }
      });
    } finally {
      _fundingOpen = false;
    }
  }

  Future<void> _checkExit(String ticket) {
    final epoch = _confirmationEpoch;
    return _run(() async {
      final decision = await widget.service.checkDeskExit(ticket);
      if (!_currentAt(epoch)) return;
      setState(() => _last = decision);
      await _read();
    });
  }

  Future<void> _showAudit() => _run(() async {
        final events = await widget.service.deskAudit();
        if (!_current) return;
        await showPreviewPanel<void>(
          context,
          _l('سجل قرارات المكتب', 'Desk decision log'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (events.isEmpty)
                    Text(_l(
                        'لم تُسجّل قرارات بعد.', 'No decisions recorded yet.')),
                  for (final event in events)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                                switch (event.event) {
                                  'review' =>
                                    _l('مراجعة المخاطر', 'Risk review'),
                                  'commit' => _l('تأكيد التنفيذ الافتراضي',
                                      'Paper execution confirmation'),
                                  'exit' => _l('فحص الخروج', 'Exit check'),
                                  'break_even_stop' => _l(
                                    'تعديل الوقف إلى التعادل',
                                    'Break-even stop adjusted',
                                  ),
                                  'trail_armed' => _l(
                                    'تفعيل الوقف المتحرك',
                                    'Trailing stop enabled',
                                  ),
                                  'trail_step' => _l(
                                    'رفع حد الوقف المتحرك',
                                    'Trailing stop tightened',
                                  ),
                                  'partial_exit' => _l(
                                    'إغلاق جزئي افتراضي',
                                    'Simulated partial close',
                                  ),
                                  'kill_enabled' => _l('تفعيل الإيقاف العام',
                                      'Global stop enabled'),
                                  'kill_disabled' => _l('تعطيل الإيقاف العام',
                                      'Global stop disabled'),
                                  _ => _l('حدث محلي', 'Local event'),
                                },
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            for (final reason in DeskPaperReason.values)
                              if (reason.name == event.reason &&
                                  reason != DeskPaperReason.admitted)
                                Text(_reason(reason)),
                            WorkbenchUtcStamp(
                              DateTime.fromMillisecondsSinceEpoch(event.atMs,
                                      isUtc: true)
                                  .toIso8601String(),
                            ),
                            if (event.ticketId case final ticket?)
                              SelectableText(ticket,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(fontSize: 12)),
                          ]),
                    ),
                ]),
          ),
        );
      });

  Widget _field(String key, String label, TextEditingController controller) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: ValueKey('quant-paper-$key'),
        enabled: _canPlan,
        controller: controller,
        maxLength: 24,
        textDirection: TextDirection.ltr,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: previewFieldDecoration(
          context,
          label: label,
        ).copyWith(counterText: ''),
        onChanged: (_) => setState(_changed),
      ),
    );
  }

  Widget _title(String title) => Text(
        title,
        style: TextStyle(
          color: PreviewPalette.of(context).ink,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      );

  String _reason(DeskPaperReason reason) => switch (reason) {
        DeskPaperReason.admitted => '',
        DeskPaperReason.halted =>
          _l('إيقاف الطوارئ مفعّل.', 'The emergency stop is active.'),
        DeskPaperReason.scope => _l('تغيّر نطاق الجلسة أو الرمز.',
            'The session or market scope changed.'),
        DeskPaperReason.stale => _l('انتهت صلاحية السعر؛ اطلب مراجعة جديدة.',
            'The quote expired; request a new review.'),
        DeskPaperReason.portfolioChanged => _l(
            'تغيّر الدفتر أو سياسة الإيقاف؛ اطلب مراجعة جديدة.',
            'The journal or halt policy changed; request a new review.'),
        DeskPaperReason.marketChanged => _l(
            'تغيّر سعر السوق؛ اطلب مراجعة جديدة.',
            'The market quote changed; request a new review.'),
        DeskPaperReason.unavailable => _l('تعذّر التحقق من السعر أو الدفتر.',
            'The quote or journal could not be verified.'),
        DeskPaperReason.invalidPlan => _l(
            'اضبط الوقف أسفل سعر العرض، والهدف فوق سعر الطلب.',
            'Set a stop below the bid and a target above the ask.'),
        DeskPaperReason.spread => _l('الفرق بين العرض والطلب يتجاوز الحد.',
            'The bid–ask spread exceeds the limit.'),
        DeskPaperReason.liquidity => _l(
            'كمية أفضل سعر غائبة أو أقل من الحد المطلوب.',
            'Best-quote size is missing or insufficient.'),
        DeskPaperReason.capital => _l('الدفتر بحاجة إلى رصيد افتراضي موجب.',
            'The journal requires a positive virtual balance.'),
        DeskPaperReason.exposure => _l('يتجاوز حجم المركز حد التعرض الافتراضي.',
            'The position exceeds the paper exposure limit.'),
        DeskPaperReason.concentration => _l(
            'يوجد بالفعل مركز مفتوح لهذا الرمز.',
            'A position is already open for this symbol.'),
        DeskPaperReason.dailyLoss => _l('بلغ الدفتر حد الخسارة اليومية.',
            'The journal reached its daily loss limit.'),
        DeskPaperReason.drawdown => _l('بلغ الدفتر حد التراجع.',
            'The journal reached its drawdown limit.'),
        DeskPaperReason.tradeRisk => _l('تتجاوز المخاطرة المقدّرة حد الصفقة.',
            'Estimated risk exceeds the per-trade limit.'),
        DeskPaperReason.stop => _l('تحقّق شرط الوقف عند فحص السعر.',
            'The stop condition was met at the quote check.'),
        DeskPaperReason.target => _l('تحقّق شرط الهدف عند فحص السعر.',
            'The target condition was met at the quote check.'),
        DeskPaperReason.manualClose => _l('سُجّل إغلاق يدوي في الدفتر.',
            'A manual close was recorded in the journal.'),
      };

  String _status(DeskPaperDecision decision) => switch (decision.state) {
        DeskPaperState.reviewed => _l('تمت مراجعة الخطة', 'Plan reviewed'),
        DeskPaperState.rejected => _l('مرفوضة', 'Rejected'),
        DeskPaperState.opened =>
          _l('مركز افتراضي مفتوح', 'Paper position open'),
        DeskPaperState.closed =>
          _l('مركز افتراضي مغلق', 'Paper position closed'),
      };

  Widget _decision(DeskPaperDecision row, {required bool history}) {
    final p = PreviewPalette.of(context);
    final outcome = _reason(row.reason);
    return Column(
      key: ValueKey(
        history
            ? 'quant-paper-history-${row.id}'
            : 'quant-paper-current-decision',
      ),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '${row.symbol} · ${_status(row)}',
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w700),
          ),
        ),
        if ((row.state == DeskPaperState.rejected ||
                row.state == DeskPaperState.closed) &&
            outcome.isNotEmpty)
          Text(outcome, style: TextStyle(color: p.muted)),
        if (row.entryPrice != null || row.exitPrice != null)
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              if (row.entryPrice case final entry?)
                Text('${_l('الدخول', 'Entry')}: $entry USDT'),
              if (row.exitPrice case final exit?)
                Text('${_l('الخروج', 'Exit')}: $exit USDT'),
              if (row.state == DeskPaperState.opened && row.stopPrice != null)
                Text(
                  key: history
                      ? ValueKey('quant-paper-stop-price-${row.id}')
                      : const Key('quant-paper-current-stop-price'),
                  '${_l('مستوى الوقف', 'Stop trigger')}: ${row.stopPrice!.toStringAsPrecision(10)} USDT',
                ),
            ],
          ),
        SelectionArea(
          child: Text(
            row.id,
            textDirection: TextDirection.ltr,
            style: TextStyle(color: p.muted, fontSize: 12),
          ),
        ),
        WorkbenchUtcStamp(
          DateTime.fromMillisecondsSinceEpoch(
            row.createdAtMs,
            isUtc: true,
          ).toIso8601String(),
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
        if (history && row.state == DeskPaperState.opened)
          PreviewAction(
            key: ValueKey('quant-paper-exit-${row.id}'),
            label: _l('تحقّق من الوقف والهدف', 'Check stop and target'),
            icon: Icons.track_changes,
            showLabel: true,
            onPressed:
                _busy || !_current ? null : () => unawaited(_checkExit(row.id)),
          ),
        if (history && row.state == DeskPaperState.opened && row.stopPrice != null)
          PreviewAction(
            key: ValueKey('quant-paper-break-even-${row.id}'),
            label: _l('ارفع الوقف إلى التعادل', 'Raise stop to break-even'),
            icon: Icons.shield_outlined,
            showLabel: true,
            onPressed: _busy || !_current || _unavailable
                ? null
                : () => unawaited(_raiseBreakEven(row)),
          ),
        if (history && row.state == DeskPaperState.opened && row.stopPrice != null)
          PreviewAction(
            key: ValueKey('quant-paper-trailing-${row.id}'),
            label: row.trailingFraction == null
                ? _l('ضبط وقف متحرك', 'Set trailing stop')
                : _l('مسافة الوقف المتحرك: ${(100 * row.trailingFraction!).toStringAsFixed(0)}٪',
                    'Trailing distance: ${(100 * row.trailingFraction!).toStringAsFixed(0)}%'),
            icon: Icons.trending_up,
            showLabel: true,
            onPressed: _busy || !_current || _unavailable
                ? null
                : () => unawaited(_armTrailing(row)),
          ),
        if (history && row.state == DeskPaperState.opened)
          PreviewAction(
            key: ValueKey('quant-paper-reduce-${row.id}'),
            label: _l('إغلاق جزء من المركز', 'Close part of position'),
            icon: Icons.remove_circle_outline,
            showLabel: true,
            onPressed: _busy || !_current || _unavailable
                ? null
                : () => unawaited(_reducePosition(row)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    final stop = _halted;
    final last = _last;
    final history = _history;
    final notices = [
      if (_suspended)
        _l('أوقف المكتب مؤقتًا. ستُستعاد حالة السجل عند العودة.',
            'The desk is paused. The journal will refresh when you return.')
      else if (!_current)
        _l(
          'انتهت هذه الجلسة. افتح المكتب مجددًا.',
          'This visit expired. Reopen the desk.',
        ),
      if (_unavailable)
        _l(
          'تعذّر تأكيد العملية. حدّث السجل قبل إعادة المحاولة.',
          'The operation could not be confirmed. Refresh the journal before retrying.',
        ),
      if (_invalid)
        _l(
          'أدخل كمية ووقفًا وهدفًا موجبة بالأرقام.',
          'Enter a positive quantity, stop and target.',
        ),
    ];
    return Scaffold(
      key: const Key('quant-paper-desk'),
      backgroundColor: p.surface,
      body: SafeArea(
        child: Column(
          children: [
            PreviewChromeBar(
              title: _l('مكتب التنفيذ الافتراضي', 'Paper Execution Desk'),
              actions: [
                PreviewAction(
                  key: const Key('quant-paper-back'),
                  icon: Icons.arrow_back,
                  label: _l('رجوع', 'Back'),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  WorkbenchSurface(
                    highlight: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _title(_l('محاكاة محلية فقط', 'Local simulation only')),
                        const SizedBox(height: 8),
                        Text(
                          _l(
                            'محاكاة شراء نقدي فقط بأسعار Binance Spot وبتأكيدك أنت. الرسوم الافتراضية: 0.1% لكل تنفيذ. لا تُرسل أوامر إلى السوق.',
                            'Cash-only long simulation at Binance Spot quotes, with your confirmation. Simulated fee: 0.1% per fill. No orders reach the market.',
                          ),
                          style: TextStyle(color: p.muted),
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                              switch (stop) {
                                true => _l(
                                    'إيقاف الطوارئ العام: مفعّل',
                                    'Global emergency stop: active',
                                  ),
                                false => _l(
                                    'إيقاف الطوارئ العام: غير مفعّل',
                                    'Global emergency stop: inactive',
                                  ),
                                null => _l(
                                    'حالة إيقاف الطوارئ غير مؤكدة',
                                    'Emergency stop status not confirmed',
                                  ),
                              },
                              key: const Key('quant-paper-halt-status')),
                        ),
                        PreviewAction(
                          key: const Key('quant-paper-toggle-halt'),
                          icon: stop == false
                              ? Icons.stop_circle_outlined
                              : Icons.play_circle_outline,
                          showLabel: true,
                          label: stop == false
                              ? _l(
                                  'أوقف الصفقات الجديدة في المكتب',
                                  'Stop all new paper positions',
                                )
                              : _l(
                                  'اسمح بمحاكاة الصفقات',
                                  'Enable paper trades',
                                ),
                          onPressed: stop == null ||
                                  _halting ||
                                  (stop == true && _busy) ||
                                  !_current
                              ? null
                              : () => unawaited(_setHalted(!stop)),
                        ),
                        Text(
                          _l(
                            'يشمل المراكز الجديدة من الشارت والمكتب، ويظل الإغلاق مسموحًا. لا يغيّر الاختبارات التاريخية المعزولة.',
                            'Applies to new positions from the chart and desk. Closures and isolated historical tests are unaffected.',
                          ),
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                        PreviewAction(
                          key: const Key('quant-paper-portfolio'),
                          icon: Icons.account_balance_wallet_outlined,
                          label: _l(
                            'افتح لوحة المحفظة',
                            'Open portfolio dashboard',
                          ),
                          showLabel: true,
                          onPressed: _current
                              ? () => unawaited(_showPortfolio())
                              : null,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (notices.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          notices.join('\n'),
                          key: const Key('quant-paper-warning'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  WorkbenchSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _title(_l('خطة محاكاة', 'Paper trade plan')),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final symbol in _symbols)
                              IntrinsicWidth(
                                child: PreviewAction(
                                  key: ValueKey(
                                    'quant-paper-symbol-${symbol.code}',
                                  ),
                                  label: symbol.code,
                                  showLabel: true,
                                  selected: symbol == _symbol,
                                  onPressed: _canPlan
                                      ? () => setState(() {
                                            if (symbol == _symbol) return;
                                            _symbol = symbol;
                                            _units.clear();
                                            _stop.clear();
                                            _target.clear();
                                            _changed();
                                          })
                                      : null,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _field(
                          'units',
                          _l('الكمية بوحدات الأصل', 'Quantity in base units'),
                          _units,
                        ),
                        _field(
                          'stop',
                          _l('سعر الوقف (USDT)', 'Stop price (USDT)'),
                          _stop,
                        ),
                        _field(
                          'target',
                          _l('سعر الهدف (USDT)', 'Target price (USDT)'),
                          _target,
                        ),
                        PreviewAction(
                          key: const Key('quant-paper-review'),
                          label: _l(
                            'راجع السعر والمخاطر',
                            'Review quote and risk',
                          ),
                          icon: Icons.fact_check_outlined,
                          showLabel: true,
                          onPressed:
                              _canPlan ? () => unawaited(_review()) : null,
                        ),
                        if (last != null)
                          Semantics(
                            liveRegion: true,
                            child: _decision(last, history: false),
                          ),
                        if (_reviewCleared)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _l('أُلغيت المراجعة السابقة. راجع السعر والمخاطر مجددًا قبل التأكيد.',
                                  'Previous review cleared. Review quote and risk again before confirming.'),
                              key: const Key('quant-paper-review-cleared'),
                            ),
                          ),
                        if (_prepared case final prepared? when _matchesReview(prepared))
                          PreviewAction(
                            key: const Key('quant-paper-confirm'),
                            label: _l(
                              'أكّد التنفيذ الافتراضي',
                              'Confirm paper execution',
                            ),
                            icon: Icons.check_circle_outline,
                            showLabel: true,
                            selected: true,
                            onPressed:
                                _canPlan ? () => unawaited(_commit(prepared)) : null,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  WorkbenchSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PreviewAction(
                          key: const Key('quant-paper-fund'),
                          label:
                              _l('أضف رصيدًا افتراضيًا', 'Add virtual balance'),
                          icon: Icons.add_circle_outline,
                          showLabel: true,
                          onPressed: _busy || _halting || !_current
                              ? null
                              : () => unawaited(_fundPaper()),
                        ),
                        if (_funded case final amount?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  _l('أُضيف رصيد افتراضي: $amount USD',
                                      'Virtual deposit recorded: $amount USD'),
                                  key: const Key('quant-paper-funded'),
                                )),
                          ),
                        _title(
                          _l('سجل التذاكر المحلية', 'Local ticket journal'),
                        ),
                        if (_lastBreakEven case final adjustment?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              key: const Key('quant-paper-break-even-receipt'),
                              _l(
                                'مستوى وقف التعادل: ${adjustment.toStringAsPrecision(10)} USDT.',
                                'Break-even stop trigger: ${adjustment.toStringAsPrecision(10)} USDT.',
                              ),
                            ),
                          ),
                        if (_lastReduction case final reduction?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              key: const Key('quant-paper-reduction-receipt'),
                              _l(
                                'أُغلق جزئيًا: ${reduction.quantity}. المتبقي: ${reduction.remainingQuantity.toStringAsPrecision(8)}.',
                                'Partially closed: ${reduction.quantity}. Remaining: ${reduction.remainingQuantity.toStringAsPrecision(8)}.',
                              ),
                            ),
                          ),
                        Text(
                          _l(
                            'يُفحص الوقف والهدف عند الطلب فقط، ولا يوجد تنفيذ في الخلفية.',
                            'Stops and targets are checked on demand only; there is no background execution.',
                          ),
                          style: TextStyle(color: p.muted),
                        ),
                        PreviewAction(
                          key: const Key('quant-paper-audit'),
                          label: _l('اعرض سجل القرارات', 'View decision log'),
                          icon: Icons.receipt_long_outlined,
                          showLabel: true,
                          onPressed: _busy || !_current
                              ? null
                              : () => unawaited(_showAudit()),
                        ),
                        PreviewAction(
                          key: const Key('quant-paper-refresh'),
                          label: _busy
                              ? _l('جارٍ العمل…', 'Working…')
                              : _l('حدّث السجل', 'Refresh journal'),
                          icon: Icons.refresh,
                          showLabel: true,
                          onPressed: _busy || !_current
                              ? null
                              : () => unawaited(_refresh()),
                        ),
                        if (history == null)
                          Text(
                            _l(
                              'لم تُؤكّد قراءة السجل.',
                              'Journal read not confirmed.',
                            ),
                          )
                        else if (history.isEmpty)
                          Text(_l('لا توجد تذاكر محفوظة.', 'No saved tickets.'))
                        else
                          for (final row in history)
                            _decision(row, history: true),
                        if (_historyHasOlder)
                          PreviewAction(
                            key: const Key('quant-paper-history-older'),
                            label: _l('التذاكر الأقدم', 'Older tickets'),
                            icon: Icons.history,
                            showLabel: true,
                            onPressed: _busy || !_current
                                ? null
                                : () => unawaited(_olderHistory()),
                          ),
                        if (!_historyIsLatest)
                          PreviewAction(
                            key: const Key('quant-paper-history-latest'),
                            label: _l('أحدث التذاكر', 'Latest tickets'),
                            icon: Icons.vertical_align_top,
                            showLabel: true,
                            onPressed: _busy || !_current
                                ? null
                                : () => unawaited(_refresh()),
                          ),
                      ],
                    ),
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

/// Read-only risk context: all numbers and mark availability come from the
/// portfolio engine. Rendering never backfills an unavailable price with zero.
class _PaperPortfolioDashboard extends StatefulWidget {
  const _PaperPortfolioDashboard({required this.load, required this.current});

  final Future<PaperPortfolioSnapshot> Function() load;
  final bool Function() current;

  @override
  State<_PaperPortfolioDashboard> createState() =>
      _PaperPortfolioDashboardState();
}

class _PaperPortfolioDashboardState extends State<_PaperPortfolioDashboard>
    with WidgetsBindingObserver {
  PaperPortfolioSnapshot? _snapshot;
  String? _question;

  Widget _portfolioAssistant(PaperPortfolioSnapshot book) {
    final stamp = DateTime.fromMillisecondsSinceEpoch(book.asOfMs, isUtc: true);
    final missing = book.missingSymbols.join(', ');
    final equity = book.equity;
    final gross = book.grossExposure;
    final complete = missing.isEmpty && equity != null && gross != null;
    final ratio = complete && equity > 0 ? 100 * gross / equity : null;
    final money = book.unrealized;
    final conflict = money != null && book.realized * money < 0;
    String explainProtection() {
      final positions = book.positions;
      if (positions.isEmpty) {
        return _l('لا توجد مراكز مفتوحة.', 'No open positions.');
      }
      final stops = positions.where((p) => p.stop != null).length;
      final targets = positions.where((p) => p.target != null).length;
      final trailing = positions.where((p) => p.trailingFraction != null).length;
      final fees = positions.map((p) => p.remainingEntryFee).whereType<double>();
      final fee = fees.length == positions.length
          ? _number(fees.fold<double>(0, (sum, value) => sum + value), places: 6)
          : '—';
      return _l(
        'من أصل ${positions.length} مركز مفتوح، سُجّل وقف لـ$stops وهدف لـ$targets ووقف متحرك لـ$trailing. رسوم دخول الكمية المتبقية ${_ltr('$fee USD')}. هذه مستويات محاكاة مسجلة ولا تضمن التنفيذ.',
        'Of ${positions.length} open positions, $stops have a recorded stop, $targets a target and $trailing a trailing stop. Remaining entry fees ${_ltr('$fee USD')}. Recorded paper levels do not guarantee execution.',
      );
    }

    final answer = switch (_question) {
      'protection' => explainProtection(),
      'risk' => ratio == null
          ? _l('يتطلب القياس أسعارًا مكتملة وحقوق ملكية موجبة.',
              'Exposure needs complete marks and positive equity.')
          : _l(
              'إجمالي التعرض ${_ltr('${_number(gross)} USD')}، أي ${_ltr('${_number(ratio)}%')} من حقوق الملكية. هذا قياس لحجم المراكز ولا يقدّر احتمال الخسارة.',
              'Gross exposure is ${_ltr('${_number(gross)} USD')}, or ${_ltr('${_number(ratio)}%')} of equity. This measures position size, not loss probability.'),
      'pnl' => _l(
          'المحقق اليوم ${_ltr('${_number(book.dailyRealized, signed: true)} USD')}. المحقق الكلي ${_ltr('${_number(book.realized, signed: true)} USD')}.',
          'Realized today ${_ltr('${_number(book.dailyRealized, signed: true)} USD')}. Total realized ${_ltr('${_number(book.realized, signed: true)} USD')}.') +
          (money == null
              ? _l(' الربح غير المحقق غير متاح.', ' Unrealized P&L unavailable.')
              : _l(' غير المحقق ${_ltr('${_number(money, signed: true)} USD')}.',
                  ' Unrealized ${_ltr('${_number(money, signed: true)} USD')}.')) +
          (conflict ? _l(' المحقق الكلي وغير المحقق باتجاهين متعاكسين.',
              ' Total realized and open P&L have opposite signs.') : ''),
      'marks' => complete
          ? _l('اكتمل تقييم ${book.positions.length} من المراكز المفتوحة عند أخذ اللقطة.',
              'All ${book.positions.length} open positions were valued at snapshot time.')
          : _l('التقييم غير مكتمل. أسعار غير متاحة أو غير مؤهلة ${_ltr(missing)}.',
              'Incomplete valuation. Missing or ineligible marks ${_ltr(missing)}.'),
      _ => '',
    };
    return WorkbenchSurface(
      child: Column(
        key: const Key('quant-portfolio-assistant'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_l('مساعد المحفظة الافتراضية', 'Paper portfolio assistant'),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final item in [
              ('risk', _l('ما حجم التعرض؟', 'How exposed am I?')),
              ('pnl', _l('فسّر الأرباح والخسائر', 'Explain P&L')),
              ('protection', _l('ما الحماية والرسوم؟', 'Protection and fees')),
              ('marks', _l('هل التقييم مكتمل؟', 'Are marks complete?')),
            ])
              ChoiceChip(
                key: ValueKey('portfolio-ask-${item.$1}'),
                label: Text(item.$2),
                selected: _question == item.$1,
                onSelected: (on) => setState(() => _question = on ? item.$1 : null),
              ),
          ]),
          if (answer.isNotEmpty) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(answer,
                key: const Key('portfolio-answer'))),
            const SizedBox(height: 8),
            Text(_l('سجل المحاكاة وأسعار Binance Spot • لقطة فورية • قراءة فقط',
                'Paper ledger and Binance Spot marks • Snapshot • Read only'),
                style: Theme.of(context).textTheme.bodySmall),
            Text(stamp.toIso8601String(), textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.bodySmall),
            Text(complete ? _l('التقييم مكتمل وقت اللقطة', 'Complete at snapshot time')
                : _l('بيانات ناقصة', 'Incomplete data'),
                key: const Key('portfolio-quality')),
          ],
        ],
      ),
    );
  }
  bool _loading = false;
  bool _failed = false;
  bool _paused = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Only the read-only valuation may resume. A confirmation on the desk
  // remains bound to the original epoch and cannot inherit this refresh.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final paused = state != AppLifecycleState.resumed;
    if (!mounted || paused == _paused) return;
    setState(() {
      _paused = paused;
      _generation++;
      _loading = false;
      _failed = false;
      _snapshot = null;
      _question = null;
    });
    if (!paused) scheduleMicrotask(_refresh);
  }

  Future<void> _refresh() async {
    if (!mounted || _paused || _loading || !widget.current()) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
      // Don't present an old mark as newly checked while awaiting data.
      _snapshot = null;
    });
    try {
      final snapshot = await widget.load();
      if (mounted && generation == _generation && widget.current()) {
        setState(() => _snapshot = snapshot);
      }
    } on Object {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  String _l(String ar, String en) => previewLabel(context, ar, en);

  String _number(num? value, {int places = 2, bool signed = false}) {
    if (value == null || !value.isFinite) return '—';
    return '${signed && value > 0 ? '+' : ''}${value.toStringAsFixed(places)}';
  }

  // Isolate numeric spans embedded in Arabic labels, especially signed P&L.
  String _ltr(String text) => '\u2066$text\u2069';

  Widget _metric(String key, String label, num? raw, {bool signed = false}) {
    final money = _number(raw, signed: signed);
    final styles = Theme.of(context).textTheme;
    final hasValue = raw != null && raw.isFinite;
    return WorkbenchSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: styles.labelMedium),
          const SizedBox(height: 4),
          Semantics(
            label: hasValue ? null : _l('غير متاح', 'Unavailable'),
            child: Text(
              hasValue ? '$money USD' : money,
              key: ValueKey('quant-portfolio-$key'),
              textDirection: TextDirection.ltr,
              style: styles.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _levels(PaperMarkedPosition pos) {
    final colors = Theme.of(context).colorScheme;
    final levels = <(String, double, Color)>[
      (_l('الدخول', 'Entry'), pos.entry, colors.primary),
      if (pos.stop != null) (_l('الوقف', 'Stop'), pos.stop!, colors.error),
      if (pos.target != null) (_l('الهدف', 'Target'), pos.target!, colors.tertiary),
      if (pos.mark != null) (_l('التقييم', 'Mark'), pos.mark!, colors.onSurface),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final low = levels.last.$2;
    final span = levels.first.$2 - low;
    return Padding(
      key: ValueKey('levels-${pos.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(children: [
        for (final (label, price, color) in levels)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(flex: 3, child: Text(label)),
              Expanded(flex: 4, child: Directionality(
                textDirection: TextDirection.ltr,
                child: Stack(alignment: Alignment.center, children: [
                  Divider(color: colors.outlineVariant),
                  Align(
                    alignment: Alignment(span == 0 ? 0 : 2 * (price-low)/span - 1, 0),
                    child: Icon(Icons.circle, size: 10, color: color),
                  ),
                ]),
              )),
              const SizedBox(width: 8),
              Expanded(flex: 5, child: Text(_number(price, places: 6),
                textDirection: TextDirection.ltr, textAlign: TextAlign.end)),
            ]),
          ),
      ]),
    );
  }

  Widget _position(PaperMarkedPosition pos) {
    final unavailable = pos.mark == null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: WorkbenchSurface(
        child: Column(
          key: ValueKey('quant-portfolio-position-${pos.id}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              pos.symbol,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            _levels(pos),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                Text(
                  pos.side == PaperSide.buy
                      ? _l('شراء', 'Long')
                      : _l('بيع', 'Short'),
                ),
                Text(
                  '${_l('الكمية', 'Quantity')}: ${_ltr(_number(pos.quantity, places: 6))}',
                ),
                Text(
                  '${_l('الدخول', 'Entry')}: ${_ltr(_number(pos.entry, places: 6))}',
                ),
                Text(
                  '${_l('التقييم', 'Mark')}: ${_ltr(_number(pos.mark, places: 6))}',
                ),
                Text(
                  '${_l('غير المحقق', 'Unrealized')}: ${_ltr(_number(pos.unrealized, signed: true))}',
                ),
                for (final (key, label, value) in [
                  ('fee', _l('رسوم دخول الكمية المتبقية', 'Remaining entry fee'), _number(pos.remainingEntryFee, places:6)),
                  ('sl', _l('وقف الخسارة', 'Stop loss'), _number(pos.stop, places:6)),
                  ('tp', _l('جني الربح', 'Take profit'), _number(pos.target, places:6)),
                  ('trail', _l('المسافة المتحركة', 'Trailing distance'),
                    pos.trailingFraction == null ? '—' : '${_number(pos.trailingFraction! * 100, places:4)}%'),
                ])
                  Text('$label · ${_ltr(value)}', key:ValueKey('position-$key-${pos.id}')),
              ],
            ),
            if (unavailable)
              Text(
                _l(
                  'لا يتوفر سعر مؤهّل لهذا المركز.',
                  'No eligible quote for this position.',
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.current() ? _snapshot : null;
    return Padding(
      key: const Key('quant-paper-portfolio-dashboard'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _l(
              'قيمة المراكز بالأسعار المؤهّلة فقط. لا تُحتسب الأسعار المفقودة بصفر.',
              'Positions use eligible quotes only. Missing prices are not treated as zero.',
            ),
          ),
          PreviewAction(
            key: const Key('quant-portfolio-refresh'),
            label: _l('حدّث تقييم المحفظة', 'Refresh portfolio marks'),
            icon: Icons.refresh,
            showLabel: true,
            onPressed: _paused || _loading || !widget.current()
                ? null
                : () => unawaited(_refresh()),
          ),
          if (_loading)
            Semantics(
              liveRegion: true,
              child: Text(_l('جارٍ احتساب المحفظة…', 'Valuing portfolio…')),
            )
          else if (snapshot == null)
            Semantics(
              liveRegion: true,
              child: Text(
                _failed
                    ? _l(
                        'تعذر جلب تقييم المحفظة. جرّب التحديث.',
                        'Portfolio valuation unavailable. Try refreshing.',
                      )
                    : _l(
                        'هذه الجلسة غير متاحة.',
                        'This session is unavailable.',
                      ),
              ),
            )
          else ...[
            WorkbenchUtcStamp(
              DateTime.fromMillisecondsSinceEpoch(
                snapshot.asOfMs,
                isUtc: true,
              ).toIso8601String(),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, size) {
                final two = size.maxWidth >= 300 &&
                    MediaQuery.textScalerOf(context).scale(12) < 19;
                final width = two ? (size.maxWidth - 8) / 2 : size.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final metric in <(String, String, num?, bool)>[
                      (
                        'equity',
                        _l('حقوق المحفظة', 'Total equity'),
                        snapshot.equity,
                        false,
                      ),
                      (
                        'cash',
                        _l('رصيد الدفتر', 'Journal cash'),
                        snapshot.cash,
                        false,
                      ),
                      (
                        'realized',
                        _l('الربح/الخسارة المحققة', 'Realized P&L'),
                        snapshot.realized,
                        true,
                      ),
                      (
                        'unrealized',
                        _l('الربح/الخسارة غير المحققة', 'Unrealized P&L'),
                        snapshot.unrealized,
                        true,
                      ),
                      (
                        'daily',
                        _l('ربح/خسارة اليوم (UTC)', 'Daily realized P&L (UTC)'),
                        snapshot.dailyRealized,
                        true,
                      ),
                      (
                        'exposure',
                        _l('إجمالي التعرض', 'Gross exposure'),
                        snapshot.grossExposure,
                        false,
                      ),
                    ])
                      SizedBox(
                        width: width,
                        child: _metric(
                          metric.$1,
                          metric.$2,
                          metric.$3,
                          signed: metric.$4,
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              _l('التراجع عن أعلى قيمة مرصودة', 'Drawdown from observed peak') +
                  ': ' +
                  (snapshot.drawdown == null
                      ? '—'
                      : _ltr('${_number(snapshot.drawdown)} USD')),
            ),
            if (snapshot.missingSymbols.isNotEmpty || snapshot.equity == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    key: const Key('quant-portfolio-missing'),
                    _l('التقييم غير مكتمل', 'Valuation incomplete') +
                        (snapshot.missingSymbols.isEmpty
                            ? '.'
                            : ': ${snapshot.missingSymbols.join(', ')}'),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Text(
              _l('المراكز الافتراضية المفتوحة', 'Open paper positions'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (snapshot.positions.isEmpty)
              Text(_l('لا توجد مراكز مفتوحة.', 'No open positions.'))
            else
              for (final position in snapshot.positions) _position(position),
            const SizedBox(height: 12),
            _portfolioAssistant(snapshot),
            const ModelEvidenceButton(),
          ],
        ],
      ),
    );
  }
}

class _PaperFundingForm extends StatefulWidget {
  const _PaperFundingForm({
    required this.parse,
    this.reductionSymbol,
    this.retryAmount,
  });
  final double? Function(String) parse;
  final String? reductionSymbol;
  final double? retryAmount;

  @override
  State<_PaperFundingForm> createState() => _PaperFundingFormState();
}

class _PaperFundingFormState extends State<_PaperFundingForm> {
  late final _amount = TextEditingController(
      text: widget.retryAmount?.toString());
  bool _invalid = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final reduction = widget.reductionSymbol != null;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.reductionSymbol case final symbol?)
          Text(widget.retryAmount != null
              ? l('تحقق من الطلب السابق للرمز $symbol بالكمية نفسها دون تكراره.',
                  'Check the previous request for $symbol with the same quantity without duplicating it.')
              : l('سيُحاكى إغلاق جزء فقط من مركز $symbol بالسعر المؤهّل وقت التنفيذ.',
                  'Simulate closing only part of the $symbol position at the eligible execution price.'))
        else
          Text(l('رصيد محاكاة محلي فقط؛ لا تُحوَّل أموال ولا يُربط حساب.',
              'Local simulation credit only. No money moves and no account is connected.')),
        const SizedBox(height: 8),
        TextField(
          key: Key(reduction ? 'quant-paper-reduce-amount' : 'quant-paper-fund-amount'),
          readOnly: widget.retryAmount != null,
          controller: _amount,
          maxLength: 14,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          onChanged: (_) {
            if (_invalid) setState(() => _invalid = false);
          },
          decoration: previewFieldDecoration(context,
                  label: reduction
                      ? l('الكمية المراد إغلاقها', 'Quantity to close')
                      : l('المبلغ الافتراضي بالدولار', 'Virtual amount in USD'))
              .copyWith(
            counterText: '',
            errorText: _invalid
                ? reduction
                    ? l('أدخل كمية موجبة.', 'Enter a positive quantity.')
                    : l('أدخل مبلغًا بين 0.01 و1,000,000.',
                        'Enter 0.01–1,000,000 USD.')
                : null,
          ),
        ),
        PreviewAction(
          key: Key(reduction ? 'quant-paper-reduce-confirm' : 'quant-paper-fund-confirm'),
          icon: Icons.check,
          label: reduction
              ? l('أكّد الإغلاق الجزئي الافتراضي', 'Confirm simulated partial close')
              : l('سجّل الإيداع الافتراضي', 'Record virtual deposit'),
          showLabel: true,
          selected: true,
          onPressed: () {
            final value = widget.retryAmount ?? widget.parse(_amount.text);
            if (value == null || (!reduction && (value < .01 || value > 1000000))) {
              setState(() => _invalid = true);
            } else if (ModalRoute.of(context)?.isCurrent == true) {
              Navigator.pop(context, value);
            }
          },
        ),
      ]),
    );
  }
}

/// Only registered levels from the requested symbol. No derived quote or fill.
List<({String label, double price, Color color})> paperChartLevels(
    PaperPortfolioSnapshot snapshot, String code, ColorScheme colors) {
  if (!deskPaperSymbols.contains(code)) return const [];
  final items = snapshot.positions.where((p) => p.symbol == code);
  return [
    for (final p in items) ...[
      (label: 'SIM #${p.id} E', price: p.entry, color: colors.primary),
      if (p.stop != null)
        (label: 'SIM #${p.id} SL', price: p.stop!, color: colors.error),
      if (p.target != null)
        (label: 'SIM #${p.id} TP', price: p.target!, color: colors.tertiary),
    ],
  ];
}
