part of 'pine_viewport_gesture_pane.dart';

typedef PineGannPath = ({String label, List<PinePriceChannelStroke> strokes});

/// Calibrated price per revealed candle, independent of pan, zoom or log y.
final class PineGannGeometry {
  const PineGannGeometry._(this.pricePerBar, this.paths, this.bands, this.clip);
  final double pricePerBar;
  final List<PineGannPath> paths;
  final List<List<Offset>> bands;
  final Rect clip;

  static const boxLevels = [0.0, .25, .382, .5, .618, .75, 1.0];
  static const fanAngles = [
    (1, 8),
    (1, 4),
    (1, 3),
    (1, 2),
    (1, 1),
    (2, 1),
    (3, 1),
    (4, 1),
    (8, 1),
  ];
  static const labels = 1 << 9;
  static const diagonals = 1 << 10;
  static int defaultMask(PineWitnessDrawingKind kind) => switch (kind) {
        PineWitnessDrawingKind.gannBox => 3 | labels,
        PineWitnessDrawingKind.gannFan => 511 | labels,
        _ => 0,
      };
  static bool validMask(PineWitnessDrawingKind kind, int mask) {
    if (kind == PineWitnessDrawingKind.gannBox) {
      return mask >= 0 && (mask & ~(3 | labels | diagonals)) == 0;
    }
    if (kind == PineWitnessDrawingKind.gannFan) {
      return mask >= 0 && mask <= (511 | labels) && (mask & 511) != 0;
    }
    return mask == 0;
  }

  bool get visible =>
      paths.any((p) => p.strokes.isNotEmpty) || bands.isNotEmpty;
  bool hit(Offset point) {
    if (!point.isFinite ||
        clip.isEmpty ||
        point.dx < clip.left ||
        point.dx > clip.right ||
        point.dy < clip.top ||
        point.dy > clip.bottom) {
      return false;
    }
    if (paths.any((p) => p.strokes.any((segment) =>
        PineWitnessTrend.distanceToSegment(point, segment.$1, segment.$2) <=
        6))) {
      return true;
    }
    // Bands are present only when fill is enabled. Test the same clipped
    // polygons the painter uses, never the bounding box of a sloping fan.
    return bands.isNotEmpty && fillPath().contains(point);
  }

  Path fillPath() {
    final path = Path();
    for (final polygon in bands) {
      path.addPolygon(polygon, true);
    }
    return path;
  }

  static PineGannGeometry? project(
    PineWitnessTrend drawing,
    Offset a,
    Offset b,
    List<int> times,
    ChartViewport viewport,
    ChartPriceScale scale,
    Size plot,
  ) {
    final i = PineWitnessTrend._indexOfTime(times, drawing.first.openUtcMs);
    final j = PineWitnessTrend._indexOfTime(times, drawing.last.openUtcMs);
    if (i == null || j == null || i == j) return null;
    final start = drawing.first.price, end = drawing.last.price;
    final slope = (end - start) / (j - i);
    final dx = b.dx - a.dx;
    if (!slope.isFinite || slope == 0 || !dx.isFinite || dx == 0) return null;
    final clip = Offset.zero & plot;
    final paths = <PineGannPath>[];
    final bands = <List<Offset>>[];

    void horizontal(double price, double x0, double x1, String label) {
      final y = scale.y(price);
      final left = math.max(0.0, math.min(x0, x1));
      final right = math.min(plot.width, math.max(x0, x1));
      if (left >= right || !y.isFinite || y < 0 || y > plot.height) return;
      paths.add((label: label, strokes: [(Offset(left, y), Offset(right, y))]));
    }

    void vertical(double x, double p0, double p1, String label) {
      if (!x.isFinite || x < 0 || x > plot.width) return;
      final low = math.max(scale.minimum, math.min(p0, p1));
      final high = math.min(scale.maximum, math.max(p0, p1));
      if (high <= low) return;
      final y0 = scale.y(low), y1 = scale.y(high);
      if (!y0.isFinite || !y1.isFinite) return;
      paths.add((
        label: label,
        strokes: [
          (
            Offset(x, y0.clamp(0.0, plot.height)),
            Offset(x, y1.clamp(0.0, plot.height))
          ),
        ]
      ));
    }

    void angled(double x0, double anchor, double x1, double m, String label) {
      final left = math.max(0.0, math.min(x0, x1));
      final right = math.min(plot.width, math.max(x0, x1));
      if (left >= right || !m.isFinite) return;
      final sections = PinePriceChannelGeometry.sample(
        left: left,
        right: right,
        anchorX: x0,
        anchorPrice: anchor,
        slope: m,
        lowerOffset: 0,
        upperOffset: 0,
        midOffset: 0,
        showLower: true,
        showUpper: false,
        showMid: false,
        showBand: false,
        scale: scale,
      );
      final strokes = sections.map((section) => section.base).nonNulls.toList();
      if (strokes.isNotEmpty) {
        paths.add((
          label: label,
          strokes: x0 <= x1
              ? strokes
              : [
                  for (final (p, q) in strokes.reversed) (q, p),
                ]
        ));
      }
    }

    var hitClip = clip;
    final mask = drawing.gannMask;
    if (drawing.kind == PineWitnessDrawingKind.gannBox) {
      for (final r in boxLevels) {
        final boundary = r == 0 || r == 1;
        final price = start * (1 - r) + end * r;
        final x = a.dx + dx * r;
        final label = boundary ? '' : '${(r * 100).toStringAsFixed(1)}%';
        if (boundary || (mask & 1) != 0) horizontal(price, a.dx, b.dx, label);
        if (boundary || (mask & 2) != 0) vertical(x, start, end, label);
      }
      if ((mask & diagonals) != 0) {
        final pts = [
          (x: a.dx, p: start),
          (x: b.dx, p: start),
          (x: a.dx, p: end),
          (x: b.dx, p: end),
        ];
        for (final corner in pts) {
          final otherX = corner.x == a.dx ? b.dx : a.dx;
          final otherPrice = corner.p == start ? end : start;
          // Normalized corner rays terminate on the opposite time edge
          // and opposite price edge at the 1/2 partition.
          final midPrice = (start / 2 + end / 2);
          final midX = (a.dx + b.dx) / 2;
          angled(corner.x, corner.p, otherX,
              (midPrice - corner.p) / (otherX - corner.x), '');
          angled(corner.x, corner.p, midX,
              (otherPrice - corner.p) / (midX - corner.x), '');
        }
        angled(a.dx, start, b.dx, (end - start) / dx, '');
        angled(a.dx, end, b.dx, (start - end) / dx, '');
      }
      if (drawing.fillEnabled) {
        final lo = math.max(scale.minimum, math.min(start, end));
        final hi = math.min(scale.maximum, math.max(start, end));
        if (hi > lo) {
          final y1 = scale.y(lo), y2 = scale.y(hi);
          if (y1.isFinite && y2.isFinite) {
            final band = Rect.fromPoints(Offset(a.dx, y1), Offset(b.dx, y2))
                .intersect(clip);
            if (!band.isEmpty)
              bands.add([
                band.topLeft,
                band.topRight,
                band.bottomRight,
                band.bottomLeft
              ]);
          }
        }
      }
    } else {
      final edge = viewport.chartX(
          index: dx > 0 ? times.length - 1 : 0,
          candleCount: times.length,
          plotWidth: plot.width);
      final origin = viewport.chartX(
          index: dx > 0 ? 0 : times.length - 1,
          candleCount: times.length,
          plotWidth: plot.width);
      // Paint stops at the last revealed candle center. The selection halo
      // must not extend into unpainted space beyond either end of the tape.
      hitClip = clip.intersect(Rect.fromLTRB(
          math.min(origin, edge), 0, math.max(origin, edge), plot.height));
      final baseSlope = (end - start) / dx;
      final active = <double>[];
      for (final (slot, (price, time)) in fanAngles.indexed) {
        if ((mask & (1 << slot)) == 0) continue;
        final m = baseSlope * price / time;
        active.add(m);
        angled(a.dx, start, edge, m, '$price×$time');
      }
      if (drawing.fillEnabled) {
        final left = math.max(0.0, math.min(a.dx, edge));
        final right = math.min(plot.width, math.max(a.dx, edge));
        if (right > left) {
          for (var k = 1; k < active.length; k++) {
            final m = active[k - 1], n = active[k];
            if (!m.isFinite || !n.isFinite) continue;
            final sections = PinePriceChannelGeometry.sample(
              left: left,
              right: right,
              anchorX: a.dx,
              anchorPrice: start,
              slope: m,
              upperSlope: n,
              lowerOffset: 0,
              upperOffset: 0,
              midOffset: 0,
              showLower: false,
              showUpper: false,
              showMid: false,
              scale: scale,
            );
            for (final s in sections) {
              if (s.band.isNotEmpty) bands.add(s.band);
            }
          }
        }
      }
    }
    return PineGannGeometry._(
        slope, List.unmodifiable(paths), List.unmodifiable(bands), hitClip);
  }
}
