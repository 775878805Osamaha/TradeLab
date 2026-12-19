part of 'pine_viewport_gesture_pane.dart';

/// Shape constraints are in projected chart pixels; the anchors remain original
/// timestamps and prices. The revealed-x clip never creates a synthetic edge.
final class PineOrientedShape {
  const PineOrientedShape._(this.clip, this.controls,
      {this.radius, this.corners = const []});
  final Rect clip;
  final List<Offset> controls, corners;
  final double? radius;

  static PineOrientedShape? circle(Offset center, Offset rim, Rect clip) {
    final r = (rim - center).distance;
    if (!center.isFinite || !rim.isFinite || !r.isFinite || r < 1 || r > 1e8)
      return null;
    return PineOrientedShape._(clip, [center, rim], radius: r);
  }

  static PineOrientedShape? rectangle(
      Offset a, Offset b, Offset widthAnchor, Rect clip) {
    if (!a.isFinite || !b.isFinite || !widthAnchor.isFinite) return null;
    final length = (b - a).distance;
    if (!length.isFinite || length < 1) return null;
    final normal = Offset((a.dy - b.dy) / length, (b.dx - a.dx) / length);
    final diff = widthAnchor - a;
    final width = diff.dx * normal.dx + diff.dy * normal.dy;
    if (!width.isFinite || width.abs() < 1) return null;
    final offset = normal * width;
    final end = b + offset, start = a + offset;
    if (!start.isFinite || !end.isFinite) return null;
    return PineOrientedShape._(clip, [a, b, widthAnchor],
        corners: [a, b, end, start]);
  }

  Rect get bounds {
    if (radius case final r?)
      return Rect.fromCircle(center: controls.first, radius: r);
    return Rect.fromLTRB(
        corners.map((p) => p.dx).reduce(math.min),
        corners.map((p) => p.dy).reduce(math.min),
        corners.map((p) => p.dx).reduce(math.max),
        corners.map((p) => p.dy).reduce(math.max));
  }

  Iterable<(Offset, Offset)> get edges sync* {
    for (var i = 0; i < corners.length; i++) {
      yield (corners[i], corners[(i + 1) % corners.length]);
    }
  }

  /// For a large circle, sample only the visible arc intervals. This avoids
  /// both skipping narrow intersections and doing work proportional to its
  /// offscreen circumference.
  Iterable<(Offset, Offset)> get visibleArcSegments sync* {
    final r = radius;
    if (r == null || clip.isEmpty || !bounds.overlaps(clip)) return;
    final center = controls.first;
    const turn = math.pi * 2;
    final knots = <double>{0, turn};
    double wrap(double angle) => angle < 0 ? angle + turn : angle;
    for (final x in [clip.left, clip.right]) {
      final edge = (x - center.dx) / r;
      if (edge >= -1 && edge <= 1) {
        final a = math.acos(edge);
        knots.add(a);
        knots.add(turn - a);
      }
    }
    for (final y in [clip.top, clip.bottom]) {
      final edge = (y - center.dy) / r;
      if (edge >= -1 && edge <= 1) {
        final a = math.asin(edge);
        knots.add(wrap(a));
        knots.add(math.pi - a);
      }
    }
    Offset point(double a) => center + Offset(math.cos(a) * r, math.sin(a) * r);
    final ordered = knots.toList()..sort();
    for (var i = 1; i < ordered.length; i++) {
      final a = ordered[i - 1], b = ordered[i];
      if (b <= a || !clip.inflate(.001).contains(point((a + b) / 2))) continue;
      final steps = (((b - a) * r) / 5).ceil().clamp(1, 128);
      var prior = point(a);
      for (var j = 1; j <= steps; j++) {
        final next = point(a + (b - a) * j / steps);
        yield (prior, next);
        prior = next;
      }
    }
  }

  bool hit(Offset point, {required bool fill}) {
    if (!clip.contains(point)) return false;
    if (radius case final r?) {
      final distance = (point - controls.first).distance;
      return (distance - r).abs() <= 7 || (fill && distance < r);
    }
    if (edges.any((edge) =>
        PineWitnessTrend.distanceToSegment(point, edge.$1, edge.$2) <= 7)) {
      return true;
    }
    return fill && (Path()..addPolygon(corners, true)).contains(point);
  }

  bool visible({required bool fill}) {
    if (clip.isEmpty || !bounds.overlaps(clip)) return false;
    if (radius case final r?) {
      final c = controls.first;
      final nearest = Offset(
        c.dx.clamp(clip.left, clip.right),
        c.dy.clamp(clip.top, clip.bottom),
      );
      final minDistance = (nearest - c).distance;
      if (minDistance > r) return false;
      if (fill) return true;
      final farthest = Offset(
        math.max((clip.left - c.dx).abs(), (clip.right - c.dx).abs()),
        math.max((clip.top - c.dy).abs(), (clip.bottom - c.dy).abs()),
      );
      return farthest.distance >= r;
    }
    return edges.any((edge) => PineWitnessDrawingProjection.hasVisibleExtent(
            edge.$1 - clip.topLeft, edge.$2 - clip.topLeft, clip.size)) ||
        (fill && hit(clip.center, fill: true));
  }
}
