import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import '../paper/paper_ledger.dart';
import '../paper/paper_trade_service.dart';
import 'preview34_ui.dart';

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
                      child: Text(l('جارٍ التحقق', 'Checking'))),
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
                    itemCount: records.length,
                    itemBuilder: (context, i) {
                      final entry = records[i];
                      final open = entry.kind == LedgerKind.openTrade;
                      final side = entry.side == PaperSide.buy
                          ? l('شراء', 'Buy')
                          : l('بيع', 'Sell');
                      return PreviewRow(
                        key: ValueKey('preview34-paper-position-${entry.id}'),
                        title:
                            '$side · ${entry.quantity} @ ${entry.entryPrice}',
                        subtitle: open
                            ? l('مفتوح · إغلاق تجريبي', 'Open · Simulate close')
                            : l(
                                'مغلق @ ${entry.exitPrice} · الربح/الخسارة: ${entry.realizedPnl}',
                                'Closed @ ${entry.exitPrice} · P/L: ${entry.realizedPnl}',
                              ),
                        onTap: open &&
                                !_working &&
                                !journal.busy &&
                                journal.error == null
                            ? () => _close(entry)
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
