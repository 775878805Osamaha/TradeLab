part of 'pine_viewport_gesture_pane.dart';

enum PineResistanceBand { guide, price, time, arc }

typedef PineResistanceStroke = ({
  Offset start,
  Offset end,
  PineResistanceBand band,
  double ratio,
});

/// Shared segment/ray clipping for projected drawing geometry. Only visible
/// centerlines are returned; callers retain their original drawing anchors.
(Offset, Offset)? _clipPineDrawingLine(Offset start, Offset end, Rect clip,
    {bool ray = false}) {
  if (clip.isEmpty || !clip.isFinite || !start.isFinite || !end.isFinite) {
    return null;
  }
  final delta = end - start;
  if (!delta.isFinite || delta == Offset.zero) return null;
  var from = 0.0, to = ray ? double.infinity : 1.0;
  bool axis(double origin, double step, double low, double high) {
    if (step == 0) return origin >= low && origin <= high;
    final lo = (low - origin) / step, hi = (high - origin) / step;
    from = math.max(from, math.min(lo, hi));
    to = math.min(to, math.max(lo, hi));
    return to > from;
  }

  if (!axis(start.dx, delta.dx, clip.left, clip.right) ||
      !axis(start.dy, delta.dy, clip.top, clip.bottom)) {
    return null;
  }
  final p = start + delta * from, q = start + delta * to;
  return p.isFinite && q.isFinite && p != q ? (p, q) : null;
}

/// Drawing-only percentage geometry. The fan's price legs interpolate in raw
/// prices, time legs in original revealed bar ordinals (not invented UTCs).
/// The arc radius is explicitly a fraction of the chart-space chord.
final class PineFibResistanceGeometry {
  const PineFibResistanceGeometry._(this.strokes, this.clip);
  final List<PineResistanceStroke> strokes;
  final Rect clip;

  static bool valid(
      PineWitnessDrawingKind kind, ChartResistanceSettings settings) {
    bool positive(List<double> items) =>
        ChartResistanceSettings.valid(items) && items.every((n) => n > 0);
    return kind.isFibResistance &&
        positive(settings.levels) &&
        positive(settings.timeLevels) &&
        (kind == PineWitnessDrawingKind.fibSpeedFan
            ? !settings.fullCircle
            : listEquals(settings.timeLevels,
                ChartResistanceSettings.standard.timeLevels));
  }

  static bool same(ChartResistanceSettings a, ChartResistanceSettings b) =>
      a.reverse == b.reverse &&
      a.showTrendLine == b.showTrendLine &&
      a.fullCircle == b.fullCircle &&
      listEquals(a.levels, b.levels) &&
      listEquals(a.timeLevels, b.timeLevels);

  static PineFibResistanceGeometry? project(PineWitnessTrend line,
      List<int> times, ChartViewport view, ChartPriceScale scale, Size plot) {
    final settings = line.resistance;
    if (times.isEmpty ||
        !plot.isFinite ||
        plot.isEmpty ||
        !view.barWidth.isFinite ||
        view.barWidth <= 0 ||
        !valid(line.kind, settings) ||
        !PineWitnessTrend.hasArea(line.kind, line.first, line.last))
      return null;
    final source = settings.reverse ? line.last : line.first;
    final target = settings.reverse ? line.first : line.last;
    final a = PineWitnessTrend.project(source, times, view, scale, plot);
    final b = PineWitnessTrend.project(target, times, view, scale, plot);
    if (a == null || b == null) return null;
    final d = b - a;
    if (!d.isFinite || d.distanceSquared < 1e-10 || !d.distanceSquared.isFinite)
      return null;
    final firstX =
        view.chartX(index: 0, candleCount: times.length, plotWidth: plot.width);
    final lastX = view.chartX(
        index: times.length - 1,
        candleCount: times.length,
        plotWidth: plot.width);
    final clip = (Offset.zero & plot).intersect(Rect.fromLTRB(
        firstX - view.barWidth / 2, 0, lastX + view.barWidth / 2, plot.height));
    final strokes = <PineResistanceStroke>[];
    if (clip.isEmpty) return PineFibResistanceGeometry._(const [], clip);

    void add(Offset start, Offset end, PineResistanceBand band, double ratio,
        {bool ray = false}) {
      if (_clipPineDrawingLine(start, end, clip, ray: ray)
          case (final p, final q)) {
        strokes.add((start: p, end: q, band: band, ratio: ratio));
      }
    }

    if (settings.showTrendLine) add(a, b, PineResistanceBand.guide, 1);
    if (line.kind == PineWitnessDrawingKind.fibSpeedFan) {
      // Both level families share the original source. Slot positions
      // interpolate display ordinals; the price targets use raw market price.
      final emitted = <Offset>{};
      for (final r in settings.levels) {
        final price = source.price + (target.price - source.price) * r;
        final p = Offset(b.dx, scale.y(price));
        if (p.isFinite && emitted.add(p))
          add(a, p, PineResistanceBand.price, r, ray: true);
      }
      for (final r in settings.timeLevels) {
        final p = Offset(a.dx + d.dx * r, b.dy);
        if (p.isFinite && emitted.add(p))
          add(a, p, PineResistanceBand.time, r, ray: true);
      }
    } else {
      final theta = math.atan2(-d.dy, -d.dx);
      final sweep = settings.fullCircle ? 2 * math.pi : math.pi;
      final corners = [
        clip.topLeft,
        clip.topRight,
        clip.bottomRight,
        clip.bottomLeft
      ];
      final furthest = corners.map((p) => (p - b).distance).reduce(math.max);
      final closestPoint = Offset(
          b.dx.clamp(clip.left, clip.right), b.dy.clamp(clip.top, clip.bottom));
      final nearest = (closestPoint - b).distance;
      for (final r in settings.levels) {
        final radius = d.distance * r;
        if (!radius.isFinite ||
            radius < .25 ||
            radius > furthest + 1 ||
            radius < nearest - 1) continue;
        // Even count makes the chosen radius pass exactly through the point
        // on the original chord, for both half- and full-circle modes.
        final steps = (radius * sweep / 5).ceil().clamp(16, 96) ~/ 2 * 2;
        Offset at(int i) {
          final t = theta - sweep / 2 + sweep * i / steps;
          return b + Offset(math.cos(t), math.sin(t)) * radius;
        }

        var prior = at(0);
        for (var i = 1; i <= steps; i++) {
          final next = at(i);
          add(prior, next, PineResistanceBand.arc, r);
          prior = next;
        }
      }
    }
    return PineFibResistanceGeometry._(List.unmodifiable(strokes), clip);
  }

  bool hit(Offset p, double weight) =>
      clip.contains(p) &&
      strokes.any((stroke) =>
          PineWitnessTrend.distanceToSegment(p, stroke.start, stroke.end) <=
          math.max(7, weight + 3));
}

final class _FibResistanceEditor extends StatefulWidget {
  const _FibResistanceEditor(this.drawing);
  final PineWitnessTrend drawing;
  @override
  State<_FibResistanceEditor> createState() => _FibResistanceEditorState();
}

final class _FibResistanceEditorState extends State<_FibResistanceEditor> {
  late final price =
      TextEditingController(text: widget.drawing.resistance.levels.join(', '));
  late final time = TextEditingController(
      text: widget.drawing.resistance.timeLevels.join(', '));
  late bool guide = widget.drawing.resistance.showTrendLine;
  late bool reverse = widget.drawing.resistance.reverse;
  late bool circle = widget.drawing.resistance.fullCircle;
  bool invalid = false;

  @override
  void dispose() {
    price.dispose();
    time.dispose();
    super.dispose();
  }

  List<double>? _read(String s) =>
      ChartResistanceSettings.parse(s.replaceAllMapped(
        RegExp(r'[٠-٩۰-۹٫]'),
        (m) {
          final c = m[0]!.codeUnitAt(0);
          return c == 0x066b
              ? '.'
              : (c >= 0x06f0 ? c - 0x06f0 : c - 0x0660).toString();
        },
      ));

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final fan = widget.drawing.kind == PineWitnessDrawingKind.fibSpeedFan;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('أدخل حتى 11 نسبة مثل 0.382 و0.618. كل مستوى هندسي فقط.',
            'Enter up to 11 ratios, e.g. 0.382, 0.618. Geometry only.')),
        TextField(
            key: const Key('resistance-price-levels'),
            controller: price,
            maxLength: 128,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                counterText: '',
                labelText: fan
                    ? l('نسب السعر', 'Price ratios')
                    : l('نسب الأقواس', 'Arc ratios'))),
        if (fan)
          TextField(
              key: const Key('resistance-time-levels'),
              controller: time,
              maxLength: 128,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                  counterText: '', labelText: l('نسب الزمن', 'Time ratios'))),
        SwitchListTile(
            key: const Key('resistance-guide'),
            value: guide,
            title: Text(l('خط المرجع', 'Trend guide')),
            onChanged: (v) => setState(() => guide = v)),
        SwitchListTile(
            key: const Key('resistance-reverse'),
            value: reverse,
            title: Text(l('عكس المرساة', 'Reverse anchors')),
            onChanged: (v) => setState(() => reverse = v)),
        if (!fan)
          SwitchListTile(
              key: const Key('resistance-full-circle'),
              value: circle,
              title: Text(l('دوائر كاملة', 'Full circles')),
              onChanged: (v) => setState(() => circle = v)),
        if (invalid)
          Text(l('أدخل نسبًا مختلفة أكبر من صفر حتى 20.',
              'Enter distinct ratios greater than zero and at most 20.')),
        Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PreviewAction(
              key: const Key('resistance-apply'),
              label: l('تطبيق المستويات', 'Apply levels'),
              showLabel: true,
              selected: true,
              onPressed: () {
                final prices = _read(price.text);
                final times = _read(time.text);
                if (prices == null || times == null) {
                  setState(() => invalid = true);
                  return;
                }
                final value = ChartResistanceSettings(
                    levels: prices,
                    timeLevels: times,
                    showTrendLine: guide,
                    reverse: reverse,
                    fullCircle: circle);
                if (!PineFibResistanceGeometry.valid(
                    widget.drawing.kind, value)) {
                  setState(() => invalid = true);
                  return;
                }
                Navigator.pop(context, value);
              },
            )),
      ]),
    );
  }
}
