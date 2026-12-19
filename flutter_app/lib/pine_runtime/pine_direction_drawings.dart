part of 'pine_viewport_gesture_pane.dart';

/// Arrowheads are display decorations on the second revealed market anchor.
/// Return the same segments to the painter and hit tester (including both wings).
List<(Offset, Offset)> pineArrowWings(Offset from, Offset tip, double width) {
  final delta = tip - from;
  final length = delta.distance;
  if (!length.isFinite || length < 4) return const [];
  final forward = delta / length;
  final normal = Offset(-forward.dy, forward.dx);
  final size = math.min(length / 2, (8 + 1.5 * width).clamp(8.0, 18.0));
  final back = tip - forward * size;
  return [
    (tip, back + normal * (size * .6)),
    (tip, back - normal * (size * .6))
  ];
}

/// Angle is relative to the visible horizontal axis, rather than an angle
/// between incompatible time and price units. Zoom/scale changes can change it.
double? pineProjectedTrendAngle(Offset first, Offset last) {
  final delta = last - first;
  if (!delta.isFinite || delta == Offset.zero) return null;
  if (delta.dy == 0) return delta.dx.isNegative ? 180 : 0;
  return math.atan2(-delta.dy, delta.dx) * 180 / math.pi;
}

String _projectedAngleLabel(double degrees, {required bool arabic}) => arabic
    ? 'زاوية العرض: \u2066${degrees.toStringAsFixed(1)}°\u2069'
    : 'View angle: ${degrees.toStringAsFixed(1)}°';

/// Invert the actual painted direction at a fixed, already-revealed candle X.
/// Raw prices are stored, not degrees or pixel positions.
abstract final class PineTrendAngleEdit {
  static double? parse(String input) {
    final value = double.tryParse(PinePositionScenario._normalizeNumber(input));
    return value != null && value.isFinite && value >= -180 && value <= 180
        ? (value == -180 ? 180 : value)
        : null;
  }

  static double? endpoint({
    required double degrees,
    required double dx,
    required double firstPrice,
    required ChartPriceScale scale,
  }) {
    if (!degrees.isFinite || degrees < -180 || degrees > 180 ||
        !dx.isFinite || dx == 0 || !firstPrice.isFinite ||
        !scale.height.isFinite || scale.height <= 0 ||
        !scale.minimum.isFinite || !scale.maximum.isFinite ||
        scale.minimum >= scale.maximum ||
        (scale.logarithmic && (!scale.usesLogarithmic || firstPrice <= 0))) {
      return null;
    }
    final magnitude = degrees.abs();
    if (magnitude == 90 || (dx > 0 ? magnitude > 90 : magnitude < 90)) {
      return null;
    }
    if (magnitude == 0 || magnitude == 180) return firstPrice;
    final from = scale.y(firstPrice);
    final to = from - dx * math.tan(degrees * math.pi / 180);
    if (!from.isFinite || !to.isFinite) return null;
    final raw = scale.price(to);
    if (!raw.isFinite || (scale.usesLogarithmic && raw <= 0)) return null;
    final check = pineProjectedTrendAngle(
      Offset(0, from), Offset(dx, scale.y(raw)));
    return check != null && (check - degrees).abs() <= 1e-7 ? raw : null;
  }
}

final class _TrendAngleEditor extends StatefulWidget {
  const _TrendAngleEditor(this.initial, this.endpoint, {required this.forward});
  final double initial;
  final double? Function(double degrees) endpoint;
  final bool forward;

  @override
  State<_TrendAngleEditor> createState() => _TrendAngleEditorState();
}

final class _TrendAngleEditorState extends State<_TrendAngleEditor> {
  late final _degrees = TextEditingController(text: widget.initial.toString());
  bool _invalid = false;

  @override
  void dispose() {
    _degrees.dispose();
    super.dispose();
  }

  void _submit() {
    final degrees = PineTrendAngleEdit.parse(_degrees.text);
    if (degrees == null || widget.endpoint(degrees) == null) {
      setState(() => _invalid = true);
    } else {
      Navigator.pop(context, degrees);
    }
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('ثبّت وقت الشمعتين والنقطة الأولى. يتغيّر سعر النقطة الثانية فقط حسب مقياس العرض الحالي.',
            'Keep both candle times and the first point. Only the second price changes, using this view’s scale.')),
        const SizedBox(height: 8),
        Text(widget.forward
          ? l('اتجاه النقطة الثانية إلى اليمين: أدخل زاوية بين \u2066−90°\u2069 و\u206690°\u2069 دون الحدّين.',
              'Second point to the right: enter an angle strictly between −90° and 90°.')
          : l('اتجاه النقطة الثانية إلى اليسار: أدخل زاوية يتجاوز مقدارها \u206690°\u2069 وحتى \u2066180°\u2069.',
              'Second point to the left: enter an angle whose magnitude is over 90° and up to 180°.')),
        TextField(
          key: const Key('drawing-angle-value'),
          controller: _degrees,
          maxLength: 27,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(
              signed: true, decimal: true),
          decoration: InputDecoration(
            counterText: '',
            labelText: l('زاوية العرض بالدرجات', 'View angle in degrees'),
            errorText: !_invalid ? null : l('لا يمكن رسم هذه الزاوية في العرض الحالي.',
                'This angle cannot be represented in the current view.')),
          onChanged: (_) {
            if (_invalid) setState(() => _invalid = false);
          },
          onSubmitted: (_) => _submit(),
        ),
        Wrap(spacing: 8, children: [
          PreviewAction(
            key: const Key('drawing-angle-cancel'),
            label: l('إلغاء', 'Cancel'), showLabel: true,
            onPressed: () => Navigator.pop(context)),
          PreviewAction(
            key: const Key('drawing-angle-apply'),
            label: l('تطبيق الزاوية', 'Apply angle'), showLabel: true,
            selected: true, onPressed: _submit),
        ]),
      ]),
    );
  }
}
