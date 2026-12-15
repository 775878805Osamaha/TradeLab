part of 'pine_viewport_gesture_pane.dart';

typedef PineFibExtensionLevel = ({
  double ratio,
  double price,
  String name,
  Offset from,
  Offset to,
});

final class PineFibExtensionGeometry {
  const PineFibExtensionGeometry(
      this.first, this.last, this.basis, this.levels);

  final Offset first, last, basis;
  final List<PineFibExtensionLevel> levels;

  bool visible(Size plot, {required bool guide}) =>
      levels.any((line) => PineWitnessDrawingProjection.hasVisibleExtent(
          line.from, line.to, plot)) ||
      guide &&
          (PineWitnessDrawingProjection.hasVisibleExtent(first, last, plot) ||
              PineWitnessDrawingProjection.hasVisibleExtent(last, basis, plot));

  bool hit(Offset point, {required bool guide, required bool fill}) {
    bool near(Offset a, Offset b) =>
        PineWitnessTrend.distanceToSegment(point, a, b) <= 6;
    if (guide && (near(first, last) || near(last, basis))) return true;
    for (final level in levels) {
      if (near(level.from, level.to)) return true;
    }
    if (!fill ||
        levels.length < 2 ||
        point.dx < levels.first.from.dx ||
        point.dx > levels.first.to.dx) {
      return false;
    }
    final a = levels.first.from.dy, b = levels.last.from.dy;
    return point.dy >= math.min(a, b) && point.dy <= math.max(a, b);
  }

  static PineFibExtensionGeometry project(
    PineWitnessTrend line,
    Offset first,
    Offset last,
    Offset basis,
    double revealedRight,
    ChartPriceScale scale,
  ) {
    final endX = math.max(basis.dx, revealedRight);
    final anchorPrice = line.channelAnchor!.price;
    final step =
        (line.last.price - line.first.price) * (line.fibReverse ? -1 : 1);
    final result = <PineFibExtensionLevel>[];
    for (final (i, ratio) in line.levels.ratios.indexed) {
      if (!line.hasLevel(i)) continue;
      final price = anchorPrice + step * ratio;
      if (!price.isFinite || scale.usesLogarithmic && price <= 0) continue;
      final y = scale.y(price);
      if (!y.isFinite) continue;
      result.add((
        ratio: ratio,
        price: price,
        name: line.levels.names[i],
        from: Offset(basis.dx, y),
        to: Offset(endX, y)
      ));
    }
    return PineFibExtensionGeometry(
        first, last, basis, List.unmodifiable(result));
  }

  Iterable<PineFibExtensionLevel> labeledLevels(Size plot) sync* {
    double? previous;
    for (final level in levels) {
      final y = level.from.dy;
      if (y < 0 ||
          y >= plot.height ||
          !PineWitnessDrawingProjection.hasVisibleExtent(
              level.from, level.to, plot) ||
          (previous != null && (previous - y).abs() < 12)) continue;
      yield level;
      previous = y;
    }
  }

  static String label(PineFibExtensionLevel level, {required bool prices}) {
    final value = '${(level.ratio * 100).toStringAsFixed(1)}%';
    return [
      value,
      if (prices) level.price.toStringAsPrecision(6),
      if (level.name.isNotEmpty) level.name,
    ].join(' · ');
  }
}
