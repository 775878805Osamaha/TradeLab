import 'package:flutter/material.dart';

import '../pine_runtime/pine_confirmed_gap_ledger.dart';
import 'preview34_ui.dart';

/// Shares the same scoped, read-only evidence presentation across event
/// charts. A replaced/reduced revealed window never retains old rows.
class Preview34EventGapLedger extends StatefulWidget {
  const Preview34EventGapLedger({
    super.key,
    required this.kind,
    required this.ledger,
  });

  final String kind;
  final PineConfirmedGapLedger? ledger;

  @override
  State<Preview34EventGapLedger> createState() => _EventGapLedgerState();
}

class _EventGapLedgerState extends State<Preview34EventGapLedger> {
  bool _open = false;

  static String _utc(int epoch) =>
      epoch < -8640000000000000 || epoch > 8640000000000000
          ? '$epoch ms UTC'
          : DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true)
              .toIso8601String();

  @override
  Widget build(BuildContext context) {
    final ledger = widget.ledger;
    if (ledger == null || ledger.count == 0) return const SizedBox.shrink();
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: PreviewAction(
            key: ValueKey('preview34-${widget.kind}-gaps'),
            label: l('الانقطاعات الزمنية: ${ledger.count}',
                'Time gaps: ${ledger.count}'),
            showLabel: true,
            selected: _open,
            onPressed: () => setState(() => _open = !_open),
          ),
        ),
        if (_open) ...[
          Text(
            l(
              'توقيت الإغلاق السابق وبداية الشمعة التالية (UTC). لا يُفترض سبب الانقطاع.',
              'Previous close and next candle open (UTC). The cause is not inferred.',
            ),
            style: TextStyle(color: palette.muted, fontSize: 12),
          ),
          if (ledger.count > ledger.recent.length)
            Text(l('تظهر أحدث ${ledger.recent.length} فجوة فقط.',
                'Only the latest ${ledger.recent.length} gaps are shown.')),
          for (final gap in ledger.recent.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                '${_utc(gap.priorCloseUtcMs)}  /  ${_utc(gap.nextOpenUtcMs)}',
                key: ValueKey(
                    'preview34-${widget.kind}-gap-${gap.nextOpenUtcMs}'),
                textDirection: TextDirection.ltr,
                style: TextStyle(color: palette.ink, fontSize: 12),
              ),
            ),
        ],
      ],
    );
  }
}
