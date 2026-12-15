part of 'pine_viewport_gesture_pane.dart';

enum PineRegressionSource {
  close,
  open,
  high,
  low;

  double read(TradeCandle bar) => switch (this) {
        close => bar.close,
        open => bar.open,
        high => bar.high,
        low => bar.low,
      };
}

/// OLS on revealed raw prices, not transformed display coordinates. Local
/// ordinals and a per-interval price origin reduce cancellation.
final class PineRegressionTrendFit {
  const PineRegressionTrendFit._(
    this.startIndex,
    this.endIndex,
    this.origin,
    this.mean,
    this.slope,
    this.sigma,
  );

  static const maxSamples = 8192;
  final int startIndex, endIndex;
  final double origin, mean, slope, sigma;
  int get samples => endIndex - startIndex + 1;

  double priceAt(double index) =>
      origin + (mean + slope * (index - startIndex - (samples - 1) / 2));

  String summary({required bool arabic}) =>
      'σ ${sigma.toStringAsPrecision(5)} · $samples ${arabic ? 'شمعة' : 'bars'}';

  static PineRegressionTrendFit? compute(
      PineWitnessTrend drawing, List<int> revealed, List<TradeCandle> raw) {
    if (drawing.kind != PineWitnessDrawingKind.regression ||
        raw.length != revealed.length) return null;
    final a = PineWitnessTrend._indexOfTime(revealed, drawing.first.openUtcMs);
    final b = PineWitnessTrend._indexOfTime(revealed, drawing.last.openUtcMs);
    if (a == null || b == null || a == b) return null;
    final start = math.min(a, b), end = math.max(a, b);
    final count = end - start + 1;
    if (count > maxSamples) return null;
    final source = drawing.regressionSource;
    final origin = source.read(raw[start]);
    if (!origin.isFinite) return null;
    final center = (count - 1) / 2.0;
    var sum = 0.0, sumCorrection = 0.0, covariance = 0.0, covCorrection = 0.0;
    for (var i = 0; i < count; i++) {
      final value = source.read(raw[start + i]) - origin;
      if (!value.isFinite) return null;
      final y = value - sumCorrection;
      final total = sum + y;
      sumCorrection = (total - sum) - y;
      sum = total;
      final product = (i - center) * value - covCorrection;
      final next = covariance + product;
      covCorrection = (next - covariance) - product;
      covariance = next;
    }
    final mean = sum / count;
    final slope = covariance / (count * (count * count - 1) / 12.0);
    var squared = 0.0, correction = 0.0;
    for (var i = 0; i < count; i++) {
      final residual = (source.read(raw[start + i]) - origin) -
          (mean + slope * (i - center));
      final term = residual * residual - correction;
      final next = squared + term;
      correction = (next - squared) - term;
      squared = next;
    }
    final sigma = math.sqrt(squared / count);
    if (!mean.isFinite || !slope.isFinite || !sigma.isFinite) return null;
    return PineRegressionTrendFit._(start, end, origin, mean, slope, sigma);
  }

  PinePriceChannelGeometry geometry(PineWitnessTrend drawing, Offset first,
      Offset last, ChartPriceScale scale, Size plot) {
    final leftEdge = math.min(first.dx, last.dx);
    final rightEdge = math.max(first.dx, last.dx);
    final left = math.max(0.0, leftEdge),
        right = math.min(plot.width, rightEdge);
    if (right <= left || rightEdge <= leftEdge) {
      return PinePriceChannelGeometry(sigma, const []);
    }
    final firstPrice = priceAt(startIndex.toDouble());
    final screenSlope = slope * (samples - 1) / (rightEdge - leftEdge);
    return PinePriceChannelGeometry(
        sigma,
        PinePriceChannelGeometry.sample(
          left: left,
          right: right,
          anchorX: leftEdge,
          anchorPrice: firstPrice,
          slope: screenSlope,
          lowerOffset: -drawing.regressionLower * sigma,
          upperOffset: drawing.regressionUpper * sigma,
          midOffset: 0,
          showLower: drawing.regressionLower > 0 && sigma > 0,
          showUpper: drawing.regressionUpper > 0 && sigma > 0,
          showMid: true,
          scale: scale,
        ));
  }
}
