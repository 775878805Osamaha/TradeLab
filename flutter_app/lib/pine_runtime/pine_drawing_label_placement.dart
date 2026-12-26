part of 'pine_viewport_gesture_pane.dart';

/// Layout-only arbitration for drawings on top of the compact chart legend.
/// Excludes the actual legend band without moving an original market anchor,
/// changing a scale, or broadening a drawing's reveal clip.
abstract final class PineDrawingLabelPlacement {
  static const clearance = 2.0;

  static Rect? place({
    required Offset preferred,
    required Size measured,
    required Rect clip,
    double legendBand = 0,
    List<Rect> occupied = const [],
  }) {
    if (!preferred.isFinite ||
        !measured.isFinite ||
        measured.isEmpty ||
        !clip.isFinite ||
        clip.isEmpty) return null;
    final top =
        math.max(clip.top, legendBand > 0 ? legendBand + clearance : clip.top);
    final bottom = clip.bottom - measured.height;
    final right = clip.right - measured.width;
    if (bottom < top || right < clip.left) return null;
    final x = preferred.dx.clamp(clip.left, right);
    final y = preferred.dy.clamp(top, bottom);
    Rect at(double py) => Rect.fromLTWH(x, py, measured.width, measured.height);
    final original = at(y);
    if (occupied.isEmpty) return original;

    // Filter horizontally once. Try the nearest free vertical slot on
    // either side of the requested label, with a deterministic tie-break.
    final blockers = [
      for (final other in occupied)
        if (original.left < other.right + clearance &&
            original.right > other.left - clearance)
          other,
    ]..sort((a, b) => a.top.compareTo(b.top));
    double down = y, up = y;
    for (final other in blockers) {
      if (down + measured.height + clearance <= other.top) break;
      if (down < other.bottom + clearance) down = other.bottom + clearance;
    }
    final byBottom = List<Rect>.of(blockers)
      ..sort((a, b) => b.bottom.compareTo(a.bottom));
    for (final other in byBottom) {
      if (up >= other.bottom + clearance) break;
      if (up + measured.height > other.top - clearance) {
        up = other.top - clearance - measured.height;
      }
    }
    if (down > bottom && up < top) return null;
    return at(up >= top && (down > bottom || y - up < down - y) ? up : down);
  }
}
