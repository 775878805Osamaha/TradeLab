import 'dart:math' as math;
import 'chart_viewport.dart';

/// Choose legible major price ticks from the *visible provider OHLC range*.
/// This module never manufactures candle data or changes any market price.
class ChartAxisTicks {
  const ChartAxisTicks._();

  /// Fit the actual vertical viewport, including user font size and
  /// resized indicator panes. This is a density target, not a data change.
  static int intervalsForHeight(double height, double fontSize) {
    if (!height.isFinite || !fontSize.isFinite || height <= 0 || fontSize <= 0) {
      return 2;
    }
    return (height / math.max(34.0, fontSize * 2.4))
      .floor().clamp(2, 24).toInt();
  }

  /// Compact mobile rulers leave additional vertical breathing room.
  static int mobileIntervals(double height,double fontSize){
    if(!height.isFinite||!fontSize.isFinite||height<=0||fontSize<=0)return 2;
    return (height/math.max(44.0,fontSize*3.2)).floor().clamp(2,18).toInt();
  }

  static double interval(double minimum, double maximum,
      {int desiredIntervals = 12}) {
    final range = maximum - minimum;
    if (!range.isFinite || range <= 0) return 1;
    final rough = range / desiredIntervals.clamp(1, 100);
    if (!rough.isFinite || rough <= 0) return range;
    final magnitude = math.pow(10, (math.log(rough) / math.ln10).floor())
        .toDouble();
    if (!magnitude.isFinite || magnitude <= 0) return rough;
    final normalized = rough / magnitude;
    const steps = [1.0, 2.0, 4.0, 5.0, 10.0];
    final base = steps.reduce((a, b) =>
        (a - normalized).abs() <= (b - normalized).abs() ? a : b);
    final step = base * magnitude;
    return step.isFinite && step > 0 ? step : rough;
  }

  static Iterable<double> ticks(double minimum, double maximum,
      {int desiredIntervals = 12}) sync* {
    final step = interval(minimum, maximum,
        desiredIntervals: desiredIntervals);
    if (!minimum.isFinite || !maximum.isFinite || maximum <= minimum) return;
    final from = minimum / step, to = maximum / step;
    if (!from.isFinite || !to.isFinite || from.abs() > 9e15 || to.abs() > 9e15) return;
    final first = from.ceil();
    final last = to.floor();
    for (var i = first; i <= last && i < first + 100; i++) {
      yield i * step;
    }
  }

  /// Relative scales use round display values, and logarithmic scales
  /// use 1/2/5 price decades across broad price ranges. Narrow log ranges
  /// retain regular price ticks, projected through the true log transform.
  static Iterable<double> forScale(ChartPriceScale scale, {int desiredIntervals = 12}) sync* {
    if (scale.usesLogarithmic && scale.maximum / scale.minimum >= 3) {
      final from = (math.log(scale.minimum) / math.ln10).floor();
      final to = (math.log(scale.maximum) / math.ln10).ceil();
      for (var power = from; power <= to && power < from + 100; power++) {
        final magnitude = math.pow(10, power).toDouble();
        for (final multiplier in [1.0, 2.0, 5.0]) {
          final price = multiplier * magnitude;
          if (price >= scale.minimum && price <= scale.maximum) yield price;
        }
      }
      return;
    }
    for (final value in ticks(scale.axisValue(scale.minimum),
        scale.axisValue(scale.maximum), desiredIntervals: desiredIntervals)) {
      yield scale.marketPriceForAxisValue(value);
    }
  }

  static int decimals(double interval) => interval >= 1 ? 2
      : interval >= .01 ? 3 : interval >= .0001 ? 5 : 7;
}
