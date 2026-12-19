part of 'pine_viewport_gesture_pane.dart';

typedef PinePriceChannelStroke = (Offset, Offset);

/// An interval of price-space rails. Clip crossings are explicit section
/// boundaries; nonpositive price continuations never turn into fake log rails.
final class PinePriceChannelSection {
  const PinePriceChannelSection(
      this.base, this.parallel, this.midline, this.band);
  final PinePriceChannelStroke? base, parallel, midline;
  final List<Offset> band;

  bool hit(Offset touch, {required bool fill}) {
    for (final stroke in [base, parallel, midline]) {
      if (stroke != null &&
          PineWitnessTrend.distanceToSegment(touch, stroke.$1, stroke.$2) <=
              5) {
        return true;
      }
    }
    if (!fill ||
        band.length != 4 ||
        touch.dx < band.first.dx ||
        touch.dx > band.last.dx) return false;
    final span = band.last.dx - band.first.dx;
    if (span <= 0) return false;
    final t = (touch.dx - band.first.dx) / span;
    final a = band.first.dy + t * (band.last.dy - band.first.dy);
    final b = band[1].dy + t * (band[2].dy - band[1].dy);
    return touch.dy >= math.min(a, b) && touch.dy <= math.max(a, b);
  }
}

final class PinePriceChannelGeometry {
  const PinePriceChannelGeometry(this.priceOffset, this.sections,
      {this.flatPrice});
  final double priceOffset;
  final double? flatPrice;
  String get offsetLabel => flatPrice != null
      ? 'P ${flatPrice!.toStringAsPrecision(6)}'
      : 'Δ ${priceOffset > 0 ? '+' : ''}${priceOffset.toStringAsPrecision(6)}';
  final List<PinePriceChannelSection> sections;

  bool get visible => sections.any((s) =>
      s.band.isNotEmpty ||
      s.base != null ||
      s.parallel != null ||
      s.midline != null);

  static PinePriceChannelGeometry? project(
    PineWitnessTrend drawing,
    Offset a,
    Offset b,
    Offset c,
    double firstRevealedX,
    double lastRevealedX,
    ChartPriceScale scale,
    Size plot,
  ) {
    final dx = b.dx - a.dx;
    if (dx == 0) return null;
    final slope = (drawing.last.price - drawing.first.price) / dx;
    double priceAt(double x) => drawing.first.price + (x - a.dx) * slope;
    final offset = drawing.channelAnchor!.price - priceAt(c.dx);
    if (drawing.kind != PineWitnessDrawingKind.priceChannel) {
      final raw = drawing.channelAnchor!.price;
      final flat = drawing.kind == PineWitnessDrawingKind.flatChannel;
      if (!offset.isFinite ||
          !slope.isFinite ||
          (flat
              ? slope == 0
              : offset.abs() <= math.max(1, raw.abs()) * 1e-10)) {
        return null;
      }
      final fenceLeft = math.max(0.0, firstRevealedX);
      final fenceRight = math.min(plot.width, lastRevealedX);
      (double, double) span(double start, double end) => (
            drawing.channelExtendLeft
                ? fenceLeft
                : math.max(fenceLeft, math.min(start, end)),
            drawing.channelExtendRight
                ? fenceRight
                : math.min(fenceRight, math.max(start, end)),
          );
      final lower = span(a.dx, b.dx);
      // For the disjoint pair, anchor the second rail at its own candle and
      // give it the same signed candle displacement as the first rail.
      final upper = flat
          ? span(math.min(a.dx, math.min(b.dx, c.dx)),
              math.max(a.dx, math.max(b.dx, c.dx)))
          : span(c.dx, c.dx + dx);
      final knots = {
        if (lower.$1 < lower.$2) ...[lower.$1, lower.$2],
        if (upper.$1 < upper.$2) ...[upper.$1, upper.$2],
      }.toList()
        ..sort();
      final rails = <PinePriceChannelSection>[];
      for (var i = 1; i < knots.length; i++) {
        final start = knots[i - 1], end = knots[i];
        final base = start >= lower.$1 && end <= lower.$2;
        final other = start >= upper.$1 && end <= upper.$2;
        if (!base && !other) continue;
        final shift = flat ? raw - drawing.first.price : offset;
        rails.addAll(sample(
          left: start,
          right: end,
          anchorX: a.dx,
          anchorPrice: drawing.first.price,
          slope: slope,
          upperSlope: flat ? 0 : slope,
          upperAnchorPrice: flat ? raw : null,
          lowerOffset: 0,
          upperOffset: shift,
          midOffset: shift / 2,
          showLower: base,
          showUpper: other,
          showMid: drawing.channelMidline && base && other,
          showBand: base && other,
          scale: scale,
        ));
      }
      return PinePriceChannelGeometry(offset, List.unmodifiable(rails),
          flatPrice: flat ? raw : null);
    }
    if (!offset.isFinite ||
        !slope.isFinite ||
        offset.abs() <=
            math.max(1, drawing.channelAnchor!.price.abs()) * 1e-10) {
      return null;
    }
    final left = math.max(
        0.0, drawing.channelExtendLeft ? firstRevealedX : math.min(a.dx, b.dx));
    final right = math.min(plot.width,
        drawing.channelExtendRight ? lastRevealedX : math.max(a.dx, b.dx));
    if (!left.isFinite || !right.isFinite || left >= right) {
      return PinePriceChannelGeometry(offset, const []);
    }
    return PinePriceChannelGeometry(
        offset,
        sample(
          left: left,
          right: right,
          anchorX: a.dx,
          anchorPrice: drawing.first.price,
          slope: slope,
          lowerOffset: 0,
          upperOffset: offset,
          midOffset: offset / 2,
          showLower: true,
          showUpper: true,
          showMid: drawing.channelMidline,
          scale: scale,
        ));
  }

  /// Sample at bounded visible x intervals and at exact price-scale crossings.
  static List<PinePriceChannelSection> sample({
    required double left,
    required double right,
    required double anchorX,
    required double anchorPrice,
    required double slope,
    double? upperSlope,
    double? upperAnchorPrice,
    bool showBand = true,
    required double lowerOffset,
    required double upperOffset,
    required double midOffset,
    required bool showLower,
    required bool showUpper,
    required bool showMid,
    required ChartPriceScale scale,
  }) {
    final secondSlope = upperSlope ?? slope;
    final slopes = [
      slope,
      secondSlope,
      secondSlope == slope ? slope : slope / 2 + secondSlope / 2
    ];
    final offsets = [lowerOffset, upperOffset, midOffset];
    final sources = upperAnchorPrice == null
        ? null
        : [
            anchorPrice + lowerOffset,
            upperAnchorPrice,
            (anchorPrice + lowerOffset) / 2 + upperAnchorPrice / 2,
          ];
    double priceAt(double x, int rail) => sources == null
        ? anchorPrice + (x - anchorX) * slopes[rail] + offsets[rail]
        : sources[rail] + (x - anchorX) * slopes[rail];
    final count = ((right - left) / 5).ceil().clamp(1, 96);
    final points = <double>{
      for (var i = 0; i <= count; i++) left + (right - left) * i / count,
    };
    // Split all scale crossings exactly; also split at the geometric pinch
    // so flat channels never emit a self-intersecting band polygon.
    for (var i = 0; i < slopes.length; i++) {
      if (slopes[i] == 0) continue;
      for (final bound in [scale.minimum, scale.maximum]) {
        final cross = anchorX + (bound - priceAt(anchorX, i)) / slopes[i];
        if (cross.isFinite && left < cross && cross < right) points.add(cross);
      }
    }
    if (slopes[0] != slopes[1]) {
      final cross = anchorX +
          (priceAt(anchorX, 1) - priceAt(anchorX, 0)) / (slopes[0] - slopes[1]);
      if (cross.isFinite && left < cross && cross < right) points.add(cross);
    }
    final xs = points.toList()..sort();
    double screen(double price) =>
        scale.y(price.clamp(scale.minimum, scale.maximum).toDouble());
    final estimate = scale.height.isFinite && scale.maximum > scale.minimum;
    if (!estimate) return const [];
    final sections = <PinePriceChannelSection>[];
    for (var i = 1; i < xs.length; i++) {
      final x = xs[i - 1], next = xs[i];
      if (next <= x) continue;
      final midpoint = (x + next) / 2;
      PinePriceChannelStroke? rail(int index) {
        final value = priceAt(midpoint, index);
        if (value < scale.minimum || value > scale.maximum || !value.isFinite)
          return null;
        final start = priceAt(x, index), end = priceAt(next, index);
        return start.isFinite && end.isFinite
            ? (Offset(x, screen(start)), Offset(next, screen(end)))
            : null;
      }

      final lower = priceAt(midpoint, 0), upper = priceAt(midpoint, 1);
      final band = showBand &&
              lower != upper &&
              math.max(lower, upper) >= scale.minimum &&
              math.min(lower, upper) <= scale.maximum &&
              [priceAt(x, 0), priceAt(x, 1), priceAt(next, 1), priceAt(next, 0)]
                  .every((v) => v.isFinite)
          ? [
              Offset(x, screen(priceAt(x, 0))),
              Offset(x, screen(priceAt(x, 1))),
              Offset(next, screen(priceAt(next, 1))),
              Offset(next, screen(priceAt(next, 0))),
            ]
          : const <Offset>[];
      sections.add(PinePriceChannelSection(showLower ? rail(0) : null,
          showUpper ? rail(1) : null, showMid ? rail(2) : null, band));
    }
    return List.unmodifiable(sections);
  }
}
