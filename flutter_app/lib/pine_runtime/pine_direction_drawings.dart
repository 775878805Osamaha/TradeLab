part of 'pine_viewport_gesture_pane.dart';

/// Arrowheads are display decorations on the second revealed market anchor.
/// Return the same segments to the painter and hit tester (including both wings).
List<(Offset, Offset)> pineArrowWings(Offset from, Offset tip, double width) {
  final delta = tip - from;
  final length = delta.distance;
  if (!length.isFinite || length < 4) return const [];
  final forward = delta / length;
  final normal = Offset(-forward.dy, forward.dx);
  final size = math.min(length / 2, (8 + 1.5 * width).clamp(8.0, 18.0));
  final back = tip - forward * size;
  return [
    (tip, back + normal * (size * .6)),
    (tip, back - normal * (size * .6))
  ];
}

/// Angle is relative to the visible horizontal axis, rather than an angle
/// between incompatible time and price units. Zoom/scale changes can change it.
double? pineProjectedTrendAngle(Offset first, Offset last) {
  final delta = last - first;
  if (!delta.isFinite || delta == Offset.zero) return null;
  if (delta.dy == 0) return delta.dx.isNegative ? 180 : 0;
  return math.atan2(-delta.dy, delta.dx) * 180 / math.pi;
}

String _projectedAngleLabel(double degrees, {required bool arabic}) => arabic
    ? 'زاوية العرض: \u2066${degrees.toStringAsFixed(1)}°\u2069'
    : 'View angle: ${degrees.toStringAsFixed(1)}°';
