import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/tradelab_data.dart';
import '../paper/paper_ledger.dart';
import '../paper/paper_journal_audit.dart';
import '../paper/paper_trade_service.dart';
import 'preview34_ui.dart';
import 'preview34_glyph.dart';

/// Readback and close for one price-eligible Binance symbol in the device journal.
class Preview34PaperJournal extends StatefulWidget {
  const Preview34PaperJournal({
    required this.symbol,
    required this.service,
    super.key,
  });

  final TradeSymbol symbol;
  final PaperTradeService service;

  @override
  State<Preview34PaperJournal> createState() => _Preview34PaperJournalState();
}

class _Preview34PaperJournalState extends State<Preview34PaperJournal> {
  bool _working = false;
  bool _failed = false;
  bool _auditExpanded = false;

  String l(String ar, String en) => previewLabel(context, ar, en);

  Future<void> _close(LedgerEntry position) async {
    if (_working || widget.service.journal.accountKey != 'local:guest') return;
    setState(() {
      _working = true;
      _failed = false;
    });
    try {
      final service = widget.service;
      final prepared = await service.prepare(widget.symbol);
      if (!mounted) return;
      final exit = prepared.quote.executionPrice(
        buy: position.side == PaperSide.sell,
      );
      final receipt = DateTime.fromMillisecondsSinceEpoch(
        prepared.quote.timestampMs,
        isUtc: true,
      ).toIso8601String();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (panel) => AlertDialog(
          title: Text(l('تأكيد إغلاق تجريبي', 'Confirm simulated close')),
          content: Text(
            l(
              'سعر الإغلاق التجريبي: $exit\nوقت استلام الجهاز (UTC): $receipt\nلا يُرسل أمر إلى الوسيط.',
              'Simulated exit: $exit\nDevice receipt time (UTC): $receipt\nNo broker order is sent.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(panel, false),
              child: Text(l('إلغاء', 'Cancel')),
            ),
            FilledButton(
              key: const Key('preview34-paper-confirm-close'),
              onPressed: () => Navigator.pop(panel, true),
              child: Text(l('سجّل الإغلاق', 'Record close')),
            ),
          ],
        ),
      );
      if (mounted && confirmed == true) {
        await service.close(position: position, prepared: prepared);
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _inspectClose(LedgerEntry entry, int generation) async {
    final journal = widget.service.journal;
    final symbol = widget.symbol.code;
    bool current() =>
        mounted &&
        identical(widget.service.journal, journal) &&
        widget.symbol.code == symbol &&
        journal.accountGeneration == generation &&
        journal.accountKey == 'local:guest' &&
        !journal.busy &&
        journal.error == null &&
        entry.accountKey == 'local:guest' &&
        entry.symbol == symbol &&
        entry.kind == LedgerKind.closedTrade &&
        journal.entries.any((row) => identical(row, entry));
    if (!current()) return;
    await showPreviewPanel<void>(
      context,
      l('تفاصيل الإغلاق التجريبي', 'Simulated close details'),
      ListenableBuilder(
        listenable: journal,
        builder: (context, _) {
          if (!current()) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l('لم يعد القيد متاحًا في هذا الدفتر.',
                  'This entry is no longer available in this journal.')),
            );
          }
          try {
            final audit = reconcilePaperJournal(
              [entry], accountKey: 'local:guest', symbol: symbol,
            );
            final closed = DateTime.fromMillisecondsSinceEpoch(
              entry.timestampMs, isUtc: true,
            ).toIso8601String();
            Widget metric(String label, String value) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label),
                  Text(value, textDirection: TextDirection.ltr,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
            );
            return Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 12),
              child: Column(
                key: const Key('preview34-paper-close-details'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '$symbol · ${entry.side == PaperSide.buy ? l('شراء', 'Buy') : l('بيع', 'Sell')}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  metric(l('وقت الإغلاق (UTC)', 'Closed at (UTC)'), closed),
                  metric(l('الكمية', 'Quantity'), '${entry.quantity}'),
                  metric(l('سعر الدخول', 'Entry price'), '${entry.entryPrice}'),
                  metric(l('سعر الخروج', 'Exit price'), '${entry.exitPrice}'),
                  metric(l('الإجمالي قبل الرسوم (USD)', 'Gross before fees (USD)'), '${audit.gross}'),
                  metric(l('الرسوم المسجلة (USD)', 'Recorded fees (USD)'), '${audit.recordedClosedFees}'),
                  metric(l('الصافي المحقق (USD)', 'Net realized (USD)'), '${audit.net}'),
                  const SizedBox(height: 8),
                  Text(l('إغلاق محلي تجريبي للقراءة فقط.',
                      'Local simulated close, read-only.')),
                ],
              ),
            );
          } on FormatException {
            return Text(l('تعذّر التحقق من القيد.', 'Could not verify journal entry.'));
          } on ArgumentError {
            return Text(l('وقت الإغلاق غير صالح.', 'The close timestamp is invalid.'));
          }
        },
      ),
      fitContent: true,
    );
  }

  // Keep the sign, decimal separator and percent mark with the value
  // inside Arabic sentences. This affects screen text only, not the journal
  // or its machine-readable export.
  String _ltrValue(Object? value) => '\u2066$value\u2069';

  String _auditText(List<LedgerEntry> records) {
    if (widget.service.journal.error != null) {
      return l('تعذّرت مراجعة القيود.', 'Unable to reconcile journal entries.');
    }
    try {
      final audit = reconcilePaperJournal(
        records,
        accountKey: 'local:guest',
        symbol: widget.symbol.code,
      );
      final rate = audit.closed == 0
          ? '—'
          : '${(100 * audit.profitable / audit.closed).toStringAsFixed(1)}%';
      return l(
        'مفتوحة: ${_ltrValue(audit.open)} · مغلقة: ${_ltrValue(audit.closed)}\n'
            'إجمالي الربح والخسارة: ${_ltrValue(audit.gross)}\n'
            'رسوم الإغلاقات المسجلة: ${_ltrValue(audit.recordedClosedFees)}\n'
            'صافي المحقق: ${_ltrValue(audit.net)}\n'
            'الإغلاقات بعد الرسوم: ${_ltrValue(audit.profitable)} رابحة · ${_ltrValue(audit.losing)} خاسرة · ${_ltrValue(audit.breakEven)} تعادل · نسبة الربح: ${_ltrValue(rate)}\n'
            'شراء: ${_ltrValue(audit.long.closed)} مغلقة · رسوم ${_ltrValue(audit.long.fees)} · صافي ${_ltrValue(audit.long.net)}\n'
            'بيع: ${_ltrValue(audit.short.closed)} مغلقة · رسوم ${_ltrValue(audit.short.fees)} · صافي ${_ltrValue(audit.short.net)}\n'
            'القيود المحلية فقط؛ لا يتضمن أسعار المراكز المفتوحة أو أوامر وقف أو موافقة مخاطر.',
        'Open: ${audit.open} · Closed: ${audit.closed}\n'
            'Gross P/L: ${audit.gross}\n'
            'Recorded closed fees: ${audit.recordedClosedFees}\n'
            'Net realized: ${audit.net}\n'
            'Closes after fees: ${audit.profitable} wins · ${audit.losing} losses · ${audit.breakEven} flat · Win rate: $rate\n'
            'Long: ${audit.long.closed} closed · Fees ${audit.long.fees} · Net ${audit.long.net}\n'
            'Short: ${audit.short.closed} closed · Fees ${audit.short.fees} · Net ${audit.short.net}\n'
            'Local entries only; no open-position valuation, stop orders or risk approval.',
      );
    } on FormatException {
      return l('تعذّرت مراجعة القيود.', 'Unable to reconcile journal entries.');
    }
  }

  Future<void> _copyAudit(int generation, String symbol) async {
    final journal = widget.service.journal;
    if (_working ||
        journal.busy ||
        journal.error != null ||
        journal.accountGeneration != generation ||
        journal.accountKey != 'local:guest' ||
        widget.symbol.code != symbol) {
      return;
    }
    try {
      // Read the current entries, not the list from the previous widget build.
      final text = encodePaperJournalAudit(
        journal.entries,
        accountKey: 'local:guest',
        symbol: symbol,
      );
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted ||
          journal.accountGeneration != generation ||
          widget.symbol.code != symbol ||
          widget.service.journal != journal) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l('نُسخ ملخص المحاكاة', 'Simulation summary copied')),
        ),
      );
    } on Object {
      if (mounted &&
          journal.accountGeneration == generation &&
          widget.symbol.code == symbol &&
          widget.service.journal == journal) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l('تعذّر نسخ الملخص', 'Could not copy summary')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final journal = widget.service.journal;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .65,
        child: ListenableBuilder(
          listenable: journal,
          builder: (context, _) {
            final records = journal.accountKey != 'local:guest'
                ? const <LedgerEntry>[]
                : [
                    for (final entry in journal.entries)
                      if (entry.accountKey == 'local:guest' &&
                          entry.symbol == widget.symbol.code &&
                          (entry.kind == LedgerKind.openTrade ||
                              entry.kind == LedgerKind.closedTrade))
                        entry,
                  ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PreviewSectionLabel(
                  l(
                    'دفتر المحاكاة المحلي · ${widget.symbol.code}',
                    'Local paper journal · ${widget.symbol.code}',
                  ),
                ),
                if (_failed || journal.error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      l(
                        'تعذّر تأكيد العملية. راجع الدفتر وحاول من جديد.',
                        'Could not verify the operation. Check the journal and try again.',
                      ),
                    ),
                  ),
                if (journal.busy || _working)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(l('جارٍ التحقق', 'Checking')),
                  ),
                if (records.isEmpty && !journal.busy && journal.error == null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      l(
                        'لا توجد مراكز محلية لهذا الرمز.',
                        'No local positions for this symbol.',
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: records.isEmpty ? 0 : records.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        final generation = journal.accountGeneration;
                        final symbol = widget.symbol.code;
                        return ExpansionTile(
                          key: ValueKey((
                            'paper-audit',
                            journal.accountGeneration,
                            widget.symbol.code,
                          )),
                          title: Text(l('مراجعة الدفتر', 'Reconcile journal')),
                          initiallyExpanded: _auditExpanded,
                          onExpansionChanged: (expanded) =>
                              setState(() => _auditExpanded = expanded),
                          trailing: AnimatedRotation(
                            turns: _auditExpanded ? .5 : 0,
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            child: PreviewGlyph(Icons.expand_more,
                              color: PreviewPalette.of(context).muted),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(_auditText(records)),
                            ),
                            TextButton.icon(
                              key: const Key('preview34-paper-copy-summary'),
                              onPressed:
                                  journal.busy ||
                                      _working ||
                                      journal.error != null
                                  ? null
                                  : () => _copyAudit(generation, symbol),
                              icon: PreviewGlyph(Icons.content_copy,
                                color: journal.busy || _working ||
                                        journal.error != null
                                    ? Theme.of(context).disabledColor
                                    : PreviewPalette.of(context).accent),
                              label: Text(
                                l(
                                  'انسخ ملخص المحاكاة',
                                  'Copy simulation summary',
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      final entry = records[i - 1];
                      final generation = journal.accountGeneration;
                      final open = entry.kind == LedgerKind.openTrade;
                      final side = entry.side == PaperSide.buy
                          ? l('شراء', 'Buy')
                          : l('بيع', 'Sell');
                      return PreviewRow(
                        key: ValueKey('preview34-paper-position-${entry.id}'),
                        title:
                            l(
                              '$side · ${_ltrValue('${entry.quantity} @ ${entry.entryPrice}')}',
                              '$side · ${entry.quantity} @ ${entry.entryPrice}',
                            ),
                        subtitle: open
                            ? l('مفتوح · إغلاق تجريبي', 'Open · Simulate close')
                            : l(
                                'مغلق @ ${_ltrValue(entry.exitPrice)} · الربح/الخسارة: ${_ltrValue(entry.realizedPnl)}',
                                'Closed @ ${entry.exitPrice} · P/L: ${entry.realizedPnl}',
                              ),
                        onTap: !_working && !journal.busy && journal.error == null
                            ? (open ? () => _close(entry) :
                                () => _inspectClose(entry, generation))
                            : null,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
