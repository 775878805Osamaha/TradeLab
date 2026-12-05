/// Price-axis labels reserve their actual painted intervals, including
/// the different heights of the last close and crosshair badges.
abstract final class ChartPriceLabelLayout {
  static double? top(double center, double height, double plotHeight) {
    if (!center.isFinite || !height.isFinite || !plotHeight.isFinite ||
        height <= 0 || height > plotHeight || center < 0 || center > plotHeight) {
      return null;
    }
    return (center - height / 2).clamp(0.0, plotHeight - height).toDouble();
  }

  static bool overlaps(double firstTop, double firstHeight,
      double secondTop, double secondHeight, {double gap = 1}) =>
    firstTop < secondTop + secondHeight + gap &&
    secondTop < firstTop + firstHeight + gap;
}

class ChartPriceLabelReservations {
  ChartPriceLabelReservations(this.plotHeight);
  final double plotHeight;
  final List<(double, double)> _occupied = [];

  double? reserve(double center, double height, {bool allowOverlap = false}) {
    final top = ChartPriceLabelLayout.top(center, height, plotHeight);
    if (top == null) return null;
    if (!allowOverlap && _occupied.any((r) =>
        ChartPriceLabelLayout.overlaps(top, height, r.$1, r.$2))) return null;
    _occupied.add((top, height));
    return top;
  }
}
