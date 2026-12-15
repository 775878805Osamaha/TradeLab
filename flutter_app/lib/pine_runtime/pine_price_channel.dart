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
  const PinePriceChannelGeometry(this.priceOffset, this.sections);
  final double priceOffset;
  String get offsetLabel =>
      'Δ ${priceOffset > 0 ? '+' : ''}${priceOffset.toStringAsPrecision(6)}';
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
    required double lowerOffset,
    required double upperOffset,
    required double midOffset,
    required bool showLower,
    required bool showUpper,
    required bool showMid,
    required ChartPriceScale scale,
  }) {
    double priceAt(double x) => anchorPrice + (x - anchorX) * slope;
    final offsets = [lowerOffset, upperOffset, midOffset];
    final count = ((right - left) / 5).ceil().clamp(1, 96);
    final points = <double>{
      for (var i = 0; i <= count; i++) left + (right - left) * i / count,
    };
    // Add the real intersections with the visible price limits for each rail.
    if (slope != 0) {
      for (final shift in offsets) {
        for (final bound in [scale.minimum, scale.maximum]) {
          final cross = anchorX + (bound - anchorPrice - shift) / slope;
          if (cross.isFinite && left < cross && cross < right)
            points.add(cross);
        }
      }
    }
    final xs = points.toList()..sort();
    double screen(double price) =>
        scale.y(price.clamp(scale.minimum, scale.maximum).toDouble());
    final estimate = scale.height.isFinite && scale.maximum > scale.minimum;
    if (!estimate) return const [];
    final sections = <PinePriceChannelSection>[];
    for (var i = 1; i < xs.length; i++) {
      final x = xs[i - 1], next = xs[i];
      final low = priceAt(x), high = priceAt(next);
      final middle = priceAt((x + next) / 2);
      if (!low.isFinite || !high.isFinite || !middle.isFinite) continue;
      PinePriceChannelStroke? rail(double shift) {
        final value = middle + shift;
        if (value < scale.minimum || value > scale.maximum || !value.isFinite) {
          return null;
        }
        return (
          Offset(x, screen(low + shift)),
          Offset(next, screen(high + shift))
        );
      }

      final band = lowerOffset != upperOffset &&
              math.max(middle + lowerOffset, middle + upperOffset) >=
                  scale.minimum &&
              math.min(middle + lowerOffset, middle + upperOffset) <=
                  scale.maximum
          ? [
              Offset(x, screen(low + lowerOffset)),
              Offset(x, screen(low + upperOffset)),
              Offset(next, screen(high + upperOffset)),
              Offset(next, screen(high + lowerOffset)),
            ]
          : const <Offset>[];
      sections.add(PinePriceChannelSection(
          showLower ? rail(lowerOffset) : null,
          showUpper ? rail(upperOffset) : null,
          showMid ? rail(midOffset) : null,
          band));
    }
    return List.unmodifiable(sections);
  }
}
