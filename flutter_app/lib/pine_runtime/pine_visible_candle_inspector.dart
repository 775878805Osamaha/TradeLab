part of 'pine_viewport_gesture_pane.dart';

/// A frozen selection of admitted raw candles with centers on the open chart.
final class PineVisibleCandleSnapshot {
  const PineVisibleCandleSnapshot._(this.rows, this.initialIndex);
  final List<PineChartCandle> rows;
  final int initialIndex;

  static PineVisibleCandleSnapshot? capture({
    required List<PineChartCandle> revealed,
    required List<TradeCandle> market,
    required List<int> opens,
    required ChartViewport viewport,
    required double width,
    int? inspected,
  }) {
    if (!width.isFinite ||
        width < 16 ||
        revealed.isEmpty ||
        market.length != revealed.length ||
        opens.length != revealed.length) {
      return null;
    }
    final left = ChartCrosshairSnap.resolve(
      viewport: viewport,
      touchX: 0,
      plotWidth: width,
      candleCount: revealed.length,
      stickToVisible: true,
    ).index;
    final right = ChartCrosshairSnap.resolve(
      viewport: viewport,
      touchX: width - .5,
      plotWidth: width,
      candleCount: revealed.length,
      stickToVisible: true,
    ).index;
    if (left == null || right == null || right < left || right - left >= 512) {
      return null;
    }
    for (var i = left; i <= right; i++) {
      final row = revealed[i];
      final c = row.candle;
      if (!identical(c, market[i]) ||
          row.openUtcMs != opens[i] ||
          row.openUtcMs < 0 ||
          row.closeUtcMs <= row.openUtcMs ||
          row.closeUtcMs > 8640000000000000 ||
          [c.open, c.high, c.low, c.close].any((x) => !x.isFinite) ||
          c.low > c.high ||
          c.open < c.low ||
          c.open > c.high ||
          c.close < c.low ||
          c.close > c.high ||
          (i > left && row.openUtcMs < revealed[i - 1].closeUtcMs)) {
        return null;
      }
    }
    final initial = inspected != null && inspected >= left && inspected <= right
        ? inspected - left
        : right - left;
    return PineVisibleCandleSnapshot._(
      List<PineChartCandle>.unmodifiable(revealed.getRange(left, right + 1)),
      initial,
    );
  }
}

final class _PineCandleStep extends Intent {
  const _PineCandleStep(this.delta);
  final int delta;
}

final class _PineVisibleCandleInspector extends StatefulWidget {
  const _PineVisibleCandleInspector(this.snapshot, this.marketLabel,
      {required this.canMark});
  final PineVisibleCandleSnapshot snapshot;
  final String? marketLabel;
  final bool canMark;

  @override
  State<_PineVisibleCandleInspector> createState() =>
      _PineVisibleCandleInspectorState();
}

final class _PineVisibleCandleInspectorState
    extends State<_PineVisibleCandleInspector> {
  late int _index = widget.snapshot.initialIndex;

  void _step(int delta) {
    final next = _index + delta;
    if (next >= 0 && next < widget.snapshot.rows.length) {
      setState(() => _index = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final row = widget.snapshot.rows[_index], c = row.candle;
    final volume = c.sourceVolume;
    String utc(int ms) =>
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    final p = PreviewPalette.of(context);
    final lines = <(String, String)>[
      (l('الافتتاح', 'Open'), c.open.toString()),
      (l('الأعلى', 'High'), c.high.toString()),
      (l('الأدنى', 'Low'), c.low.toString()),
      (l('الإغلاق', 'Close'), c.close.toString()),
      (
        l('الحجم', 'Volume'),
        volume != null && volume.isFinite && volume >= 0
            ? volume.toString()
            : l('غير متوفر', 'Unavailable'),
      ),
      (l('وقت الافتتاح UTC', 'Opened UTC'), utc(row.openUtcMs)),
      (l('نهاية الفترة UTC', 'Window end UTC'), utc(row.closeUtcMs)),
    ];
    return FocusableActionDetector(
      autofocus: true,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowLeft): _PineCandleStep(-1),
        SingleActivator(LogicalKeyboardKey.arrowRight): _PineCandleStep(1),
      },
      actions: {
        _PineCandleStep: CallbackAction<_PineCandleStep>(
          onInvoke: (intent) {
            _step(intent.delta);
            return null;
          },
        ),
      },
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.marketLabel case final label? when label.isNotEmpty)
              Text(label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: p.ink, fontWeight: FontWeight.w600)),
            Text(
              l(
                'أسعار المصدر قبل أي تحويل للشارت. هذه اللقطة لا تتحدّث.',
                'Source prices before any chart transform. This snapshot does not update.',
              ),
              style: TextStyle(color: p.muted),
            ),
            Row(
              children: [
                PreviewAction(
                  key: const Key('visible-candle-earlier'),
                  label: l('الشمعة الأسبق ظهورًا', 'Earlier visible candle'),
                  icon: Icons.skip_previous,
                  onPressed: _index == 0 ? null : () => _step(-1),
                ),
                Expanded(
                  child: Text(
                    '${_index + 1} / ${widget.snapshot.rows.length}',
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                  ),
                ),
                PreviewAction(
                  key: const Key('visible-candle-later'),
                  label: l('الشمعة التالية الظاهرة', 'Later visible candle'),
                  icon: Icons.skip_next,
                  onPressed: _index + 1 == widget.snapshot.rows.length
                      ? null
                      : () => _step(1),
                ),
              ],
            ),
            Semantics(
              liveRegion: true,
              container: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    row.confirmed
                        ? l('شمعة مؤكدة', 'Confirmed candle')
                        : l(
                            'شمعة غير مؤكدة في هذه اللقطة',
                            'Unconfirmed in this snapshot',
                          ),
                    key: const Key('visible-candle-confirmed'),
                  ),
                  for (final (name, value) in lines)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                          Text(
                            value,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              color: p.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (widget.canMark)
              PreviewAction(
                key: const Key('visible-candle-mark'),
                label: l('حدّد الشمعة المغلقة على الشارت',
                    'Mark closed candle on chart'),
                icon: Icons.my_location,
                showLabel: true,
                onPressed: row.confirmed ? () => Navigator.pop(context, row) : null,
              ),
          ],
        ),
      ),
    );
  }
}
