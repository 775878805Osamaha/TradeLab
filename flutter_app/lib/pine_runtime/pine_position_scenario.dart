part of 'pine_viewport_gesture_pane.dart';

/// A user-entered horizon in display bar slots, not a future UTC timestamp,
/// inferred market bar, target hit, recommendation, or execution.
typedef PineScenarioTarget = ({int slots, double price});

final class PinePositionScenario {
  const PinePositionScenario._(
      this.source, this.destination, this.target, this.clip);
  final Offset source, destination;
  final PineScenarioTarget target;
  final Rect clip;
  static const maxSlots = 512;

  static String _normalizeNumber(String value) =>
      value.trim().replaceAllMapped(RegExp(r'[٠-٩۰-۹٫−]'), (match) {
        final code = match[0]!.codeUnitAt(0);
        if (code == 0x066b) return '.';
        if (code == 0x2212) return '-';
        return (code >= 0x06f0 ? code - 0x06f0 : code - 0x0660).toString();
      });

  static PineScenarioTarget? fromText(String slots, String price) {
    final target = (
      slots: int.tryParse(_normalizeNumber(slots)) ?? 0,
      price: double.tryParse(_normalizeNumber(price)) ?? double.nan
    );
    return valid(target) ? target : null;
  }

  static bool valid(PineScenarioTarget value) =>
      value.slots >= 1 && value.slots <= maxSlots && value.price.isFinite;

  static PineScenarioTarget? pick(
      PineWitnessAnchor source,
      Offset at,
      List<int> revealed,
      ChartViewport view,
      ChartPriceScale scale,
      Size plot) {
    if (!at.isFinite ||
        !(Offset.zero & plot).contains(at) ||
        !view.barWidth.isFinite ||
        view.barWidth <= 0) return null;
    final anchor =
        PineWitnessTrend.project(source, revealed, view, scale, plot);
    if (anchor == null) return null;
    final delta = (at.dx - anchor.dx) / view.barWidth;
    if (!delta.isFinite || delta < .5 || delta > maxSlots + .5) return null;
    final target = (slots: delta.round(), price: scale.price(at.dy));
    return valid(target) ? target : null;
  }

  static PinePositionScenario? project(
      PineWitnessTrend line,
      List<int> revealed,
      ChartViewport view,
      ChartPriceScale scale,
      Size plot) {
    final target = line.scenarioTarget;
    if (target == null ||
        !valid(target) ||
        !view.barWidth.isFinite ||
        view.barWidth <= 0 ||
        !plot.isFinite ||
        plot.isEmpty) return null;
    final source =
        PineWitnessTrend.project(line.first, revealed, view, scale, plot);
    if (source == null) return null;
    final destination =
        Offset(source.dx + view.barWidth * target.slots, scale.y(target.price));
    return destination.isFinite
        ? PinePositionScenario._(
            source, destination, target, Offset.zero & plot)
        : null;
  }

  bool get visible => PineWitnessDrawingProjection.hasVisibleExtent(
      source, destination, clip.size);

  bool hit(Offset point, double weight) =>
      clip.contains(point) &&
      PineWitnessTrend.distanceToSegment(point, source, destination) <=
          math.max(7, weight + 3);
}

final class _PositionScenarioEditor extends StatefulWidget {
  const _PositionScenarioEditor(this.original, {required this.positiveOnly});
  final PineScenarioTarget original;
  final bool positiveOnly;
  @override
  State<_PositionScenarioEditor> createState() =>
      _PositionScenarioEditorState();
}

final class _PositionScenarioEditorState
    extends State<_PositionScenarioEditor> {
  late final _target =
      TextEditingController(text: widget.original.price.toString());
  late final _slots =
      TextEditingController(text: widget.original.slots.toString());
  bool invalid = false;

  @override
  void dispose() {
    _target.dispose();
    _slots.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('رسم يدوي فقط. لا أوامر ولا تتبّع للنتيجة.',
            'Manual drawing only. No orders or outcome tracking.')),
        TextField(
          key: const Key('scenario-target-price'),
          controller: _target,
          maxLength: 32,
          textDirection: TextDirection.ltr,
          keyboardType: const TextInputType.numberWithOptions(
              decimal: true, signed: true),
          decoration: InputDecoration(
              labelText: l('سعر الهدف', 'Target price'), counterText: ''),
        ),
        TextField(
          key: const Key('scenario-target-slots'),
          controller: _slots,
          maxLength: 4,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
              labelText:
                  l('المسافة بعد المصدر (خانات شموع)', 'Slots after source'),
              counterText: ''),
        ),
        if (invalid)
          Text(l('أدخل سعرًا صالحًا ومسافة من 1 إلى 512.',
              'Enter a valid price and 1–512 slots.')),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: PreviewAction(
            key: const Key('scenario-target-apply'),
            label: l('تطبيق الهدف', 'Apply target'),
            showLabel: true,
            selected: true,
            onPressed: () {
              final target =
                  PinePositionScenario.fromText(_slots.text, _target.text);
              if (target == null ||
                  (widget.positiveOnly && target.price <= 0)) {
                setState(() => invalid = true);
                return;
              }
              Navigator.pop(context, target);
            },
          ),
        ),
      ]),
    );
  }
}
