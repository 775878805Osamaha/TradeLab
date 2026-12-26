part of 'pine_viewport_gesture_pane.dart';

/// Raw price differences only. Never uses account data, quantities, orders,
/// quotes outside the revealed prefix, or the chosen visual axis transform.
final class PinePositionDistances {
  const PinePositionDistances._(this.entry, this.stop, this.target, this.risk,
      this.reward, this.rewardRisk);

  final double entry, stop, target, risk, reward, rewardRisk;

  static PinePositionDistances? validate(
      PineWitnessDrawingKind kind, double entry, double stop, double target) {
    if (!kind.isPosition ||
        !entry.isFinite ||
        !stop.isFinite ||
        !target.isFinite) return null;
    final long = kind == PineWitnessDrawingKind.longPosition;
    final risk = long ? entry - stop : stop - entry;
    final reward = long ? target - entry : entry - target;
    if (!risk.isFinite || !reward.isFinite || risk <= 0 || reward <= 0)
      return null;
    final ratio = reward / risk;
    if (!ratio.isFinite || ratio <= 0) return null;
    return PinePositionDistances._(entry, stop, target, risk, reward, ratio);
  }

  String summary({required bool arabic}) {
    final value = rewardRisk.toStringAsPrecision(3);
    return arabic ? 'العائد ÷ المخاطرة: $value' : 'Reward ÷ risk: $value';
  }
}

final class PinePositionGeometry {
  const PinePositionGeometry(
      this.distances, this.entry, this.stop, this.target);
  final PinePositionDistances distances;
  final Offset entry, stop, target;

  double get left => math.min(entry.dx, math.min(stop.dx, target.dx));
  double get right => math.max(entry.dx, math.max(stop.dx, target.dx));
  Rect _zone(Offset against) => Rect.fromLTRB(left,
      math.min(entry.dy, against.dy), right, math.max(entry.dy, against.dy));
  Rect get risk => _zone(stop);
  Rect get reward => _zone(target);
  Rect get bounds => risk.expandToInclude(reward);

  bool hit(Offset point, {required bool fill}) {
    if (fill && bounds.contains(point)) return true;
    for (final y in [entry.dy, stop.dy, target.dy]) {
      if (PineWitnessTrend.distanceToSegment(
              point, Offset(left, y), Offset(right, y)) <=
          5) {
        return true;
      }
    }
    return PineWitnessTrend.distanceToSegment(
                point, bounds.topLeft, bounds.bottomLeft) <=
            5 ||
        PineWitnessTrend.distanceToSegment(
                point, bounds.topRight, bounds.bottomRight) <=
            5;
  }
}

class _PinePositionPriceEditor extends StatefulWidget {
  const _PinePositionPriceEditor(this.initial, {required this.requirePositive});
  final PineWitnessTrend initial;
  final bool requirePositive;

  @override
  State<_PinePositionPriceEditor> createState() =>
      _PinePositionPriceEditorState();
}

class _PinePositionPriceEditorState extends State<_PinePositionPriceEditor> {
  late final _prices = [
    for (final anchor in [
      widget.initial.first,
      widget.initial.last,
      widget.initial.channelAnchor!
    ])
      TextEditingController(text: anchor.price.toString()),
  ];
  bool _invalid = false;
  bool _invalidLog = false;

  @override
  void dispose() {
    for (final entry in _prices) {
      entry.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final values = _prices
        .map((field) => double.tryParse(
            _FibLevelEditorState._normalizedPercent(field.text)))
        .toList();
    final invalidLog = widget.requirePositive &&
        values.any((value) => value != null && value <= 0);
    if (values.any((value) => value == null) ||
        invalidLog ||
        PinePositionDistances.validate(
              widget.initial.kind,
              values[0]!,
              values[1]!,
              values[2]!,
            ) ==
            null) {
      setState(() {
        _invalid = true;
        _invalidLog = invalidLog;
      });
      return;
    }
    PineWitnessAnchor anchor(PineWitnessAnchor old, int i) =>
        (openUtcMs: old.openUtcMs, price: values[i]!);
    Navigator.pop(
        context,
        widget.initial.copyWith(
            first: anchor(widget.initial.first, 0),
            last: anchor(widget.initial.last, 1),
            channelAnchor: anchor(widget.initial.channelAnchor!, 2)));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final bullish = widget.initial.kind == PineWitnessDrawingKind.longPosition;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('رسم توضيحي فقط؛ لا يرسل أي أمر.',
            'Drawing only. No order is placed.')),
        for (final (i, (id, ar, en)) in const [
          ('entry', 'سعر الدخول', 'Entry price'),
          ('stop', 'سعر الوقف', 'Stop price'),
          ('target', 'سعر الهدف', 'Target price'),
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextField(
              key: ValueKey('position-price-$id'),
              controller: _prices[i],
              textDirection: TextDirection.ltr,
              keyboardType: const TextInputType.numberWithOptions(
                  signed: true, decimal: true),
              maxLength: 24,
              enableIMEPersonalizedLearning: false,
              onChanged: (_) {
                if (_invalid) setState(() => _invalid = false);
              },
              decoration: previewFieldDecoration(context, label: l(ar, en))
                  .copyWith(counterText: ''),
            ),
          ),
        if (_invalid)
          Text(
            _invalidLog
                ? l('المقياس اللوغاريتمي يتطلب أسعارًا موجبة.',
                    'Log scale requires positive prices.')
                : bullish
                    ? l('للشراء: الوقف أقل من الدخول والهدف أعلى منه.',
                        'Long: stop below entry, target above entry.')
                    : l('للبيع: الوقف أعلى من الدخول والهدف أقل منه.',
                        'Short: stop above entry, target below entry.'),
            key: const Key('position-invalid-prices'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
          IntrinsicWidth(
              child: PreviewAction(
            label: l('إلغاء', 'Cancel'),
            showLabel: true,
            onPressed: () => Navigator.pop(context),
          )),
          IntrinsicWidth(
              child: PreviewAction(
            key: const Key('position-price-apply'),
            label: l('تطبيق الأسعار', 'Apply prices'),
            showLabel: true,
            selected: true,
            onPressed: _apply,
          )),
        ]),
      ]),
    );
  }
}
