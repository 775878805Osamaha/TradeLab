import 'dart:ui';

import 'chart_viewport.dart';

/// Translate an original handle, rather than snapping its center to a
/// finger that landed somewhere inside its expanded hit target.
abstract final class ChartDrawingDrag {
  static Offset? translatedHandle(Offset original, Offset initialFinger,
      Offset currentFinger) {
    if (!original.isFinite || !initialFinger.isFinite ||
        !currentFinger.isFinite) return null;
    final result = original + (currentFinger - initialFinger);
    return result.isFinite ? result : null;
  }

  static double? translatedPrice(double original, double initialY,
      double currentY, ChartPriceScale scale) {
    if (!original.isFinite || !initialY.isFinite || !currentY.isFinite ||
        !scale.height.isFinite || scale.height <= 0) return null;
    final dy = currentY - initialY;
    if (dy == 0) return original;
    final projected = scale.y(original) + dy;
    if (!projected.isFinite) return null;
    final price = scale.price(projected.clamp(0.0, scale.height).toDouble());
    return price.isFinite ? price : null;
  }

  /// A second finger transfers ownership to navigation for the rest of
  /// this gesture. Returning to one finger must not resume the old edit.
  static bool yieldsToNavigation(int pointerCount, bool hadMultiTouch) =>
      pointerCount > 1 || hadMultiTouch;
}
