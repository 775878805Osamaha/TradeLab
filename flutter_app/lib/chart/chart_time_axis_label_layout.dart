/// Prevents time-axis labels from colliding with one another or with
/// a reserved timezone label in narrow Android layouts.
///
/// This class does not alter market timestamps or candle positions.
class ChartTimeAxisLabelLayout {
  ChartTimeAxisLabelLayout({
    required this.plotWidth,
    this.leftInset = 40,
    this.gap = 6,
  });

  final double plotWidth;
  final double leftInset;
  final double gap;
  final List<(double, double)> _occupied = [];

  /// Reserves an already-measured label. Never clip or silently move candle
  /// timestamps into unrelated axis positions to make a label fit.
  bool reserve({required double left, required double right}) {
    if (!left.isFinite || !right.isFinite || plotWidth <= 0 ||
        left < leftInset || right > plotWidth || right <= left) {
      return false;
    }
    for (final (existingLeft, existingRight) in _occupied) {
      if (left < existingRight + gap && right > existingLeft - gap) {
        return false;
      }
    }
    _occupied.add((left, right));
    return true;
  }

  /// Reserve important calendar/session labels before ordinary clock marks.
  /// Preserve source order within each priority and never displace a badge
  /// that was reserved before this call.
  List<int> reservePrioritized(
      List<({double centerX, double width, bool major})> candidates) {
    final accepted = <int>[];
    for (final major in [true, false]) {
      for (var i = 0; i < candidates.length; i++) {
        final candidate = candidates[i];
        if (candidate.major != major) continue;
        if (reserveCentered(centerX: candidate.centerX, width: candidate.width)) {
          accepted.add(i);
        }
      }
    }
    return accepted;
  }

  /// Draw only when the complete measured label fits the available space.
  bool reserveCentered({required double centerX, required double width}) {
    if (!centerX.isFinite || !width.isFinite || width <= 0) {
      return false;
    }
    return reserve(left: centerX - width / 2, right: centerX + width / 2);
  }
}
