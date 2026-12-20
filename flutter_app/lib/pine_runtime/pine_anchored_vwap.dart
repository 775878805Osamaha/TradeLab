part of 'pine_viewport_gesture_pane.dart';

enum PineAnchoredVwapSource {
  hlc3,
  close,
  open,
  high,
  low,
  hl2,
  ohlc4;

  double read(TradeCandle bar) => switch (this) {
        hlc3 => bar.high / 3 + bar.low / 3 + bar.close / 3,
        close => bar.close,
        open => bar.open,
        high => bar.high,
        low => bar.low,
        hl2 => bar.high / 2 + bar.low / 2,
        ohlc4 => bar.open / 4 + bar.high / 4 + bar.low / 4 + bar.close / 4,
      };
}

enum PineAnchoredVwapStatus {
  complete,
  missingVolume,
  missingCandle,
  noTrades,
  limit,
  badPrice
}

final class PineAnchoredVwapFit {
  const PineAnchoredVwapFit._(
      this.anchor, this.anchorPrice, this.prices, this.status);
  static const maxSamples = 8192;
  final int anchor;
  final double anchorPrice;
  final List<double?> prices;
  final PineAnchoredVwapStatus status;
  double? get value => prices.isEmpty ? null : prices.last;
  int get end => anchor + prices.length - 1;

  static PineAnchoredVwapFit? compute(
      PineWitnessTrend drawing, List<int> times, List<TradeCandle> raw, {
    int? intervalMs,
  }) {
    if (drawing.kind != PineWitnessDrawingKind.anchoredVwap ||
        times.length != raw.length ||
        (intervalMs != null && intervalMs <= 0)) return null;
    final anchor =
        PineWitnessTrend._indexOfTime(times, drawing.first.openUtcMs);
    if (anchor == null) return null;
    final source = drawing.anchoredVwapSource;
    final anchorPrice = source.read(raw[anchor]);
    if (!anchorPrice.isFinite) {
      return PineAnchoredVwapFit._(
          anchor, 0, const [], PineAnchoredVwapStatus.badPrice);
    }
    if (times.length - anchor > maxSamples) {
      return PineAnchoredVwapFit._(
          anchor, anchorPrice, const [], PineAnchoredVwapStatus.limit);
    }
    final prices = <double?>[];
    var weight = 0.0, weightError = 0.0, value = 0.0, valueError = 0.0;
    double? origin;
    var status = PineAnchoredVwapStatus.complete;
    for (var i = anchor; i < raw.length; i++) {
      // A missing candle is unknown traded volume, not an empty interval.
      // Ignore pre-anchor history; Replay callers pass only revealed bars.
      if (i > anchor &&
          intervalMs != null &&
          times[i] - times[i - 1] != intervalMs) {
        status = PineAnchoredVwapStatus.missingCandle;
        break;
      }
      final row = raw[i];
      final volume = row.sourceVolume;
      if (volume == null || !volume.isFinite || volume < 0) {
        status = PineAnchoredVwapStatus.missingVolume;
        break;
      }
      if (volume == 0) {
        prices.add(prices.lastOrNull);
        continue;
      }
      final price = source.read(row);
      if (!price.isFinite) {
        status = PineAnchoredVwapStatus.badPrice;
        break;
      }
      origin ??= price;
      final w = volume - weightError;
      final nextWeight = weight + w;
      weightError = (nextWeight - weight) - w;
      weight = nextWeight;
      final weighted = (price - origin) * volume - valueError;
      final nextValue = value + weighted;
      valueError = (nextValue - value) - weighted;
      value = nextValue;
      final vwap = origin + value / weight;
      if (!weight.isFinite || !vwap.isFinite || !value.isFinite) {
        status = PineAnchoredVwapStatus.badPrice;
        break;
      }
      prices.add(vwap);
    }
    if (status == PineAnchoredVwapStatus.complete && weight == 0) {
      status = PineAnchoredVwapStatus.noTrades;
    }
    return PineAnchoredVwapFit._(
        anchor, anchorPrice, List.unmodifiable(prices), status);
  }

  PineAnchoredVwapGeometry geometry(
    ChartViewport viewport,
    int count,
    ChartPriceScale scale,
    Size plot,
  ) {
    final (start, stop) = viewport.visibleIndices(
        plotWidth: plot.width, candleCount: count, overdraw: 2);
    final paths = <List<Offset>>[];
    var points = <Offset>[];
    for (var i = math.max(anchor, start); i < math.min(end + 1, stop); i++) {
      final price = prices[i - anchor];
      if (price == null || (scale.usesLogarithmic && price <= 0)) {
        if (points.isNotEmpty) paths.add(points);
        points = [];
        continue;
      }
      final point = Offset(
          viewport.chartX(index: i, plotWidth: plot.width, candleCount: count),
          scale.y(price));
      if (!point.isFinite) {
        if (points.isNotEmpty) paths.add(points);
        points = [];
        continue;
      }
      points.add(point);
    }
    if (points.isNotEmpty) paths.add(points);
    final atEnd = end >= start &&
        end < stop &&
        points.isNotEmpty &&
        value != null &&
        (!scale.usesLogarithmic || value! > 0);
    return PineAnchoredVwapGeometry(paths, atEnd ? points.last : null);
  }
}

final class PineAnchoredVwapGeometry {
  const PineAnchoredVwapGeometry(this.paths, this.endPoint);
  final List<List<Offset>> paths;
  final Offset? endPoint;

  bool visible(Size plot) {
    for (final points in paths) {
      if (points.length == 1 && (Offset.zero & plot).contains(points.single))
        return true;
      for (var i = 1; i < points.length; i++) {
        if (PineWitnessDrawingProjection.hasVisibleExtent(
            points[i - 1], points[i], plot)) return true;
      }
    }
    return false;
  }

  bool hit(Offset point) {
    for (final points in paths) {
      if (points.length == 1 && (points.single - point).distance <= 6)
        return true;
      for (var i = 1; i < points.length; i++) {
        if (PineWitnessTrend.distanceToSegment(
                point, points[i - 1], points[i]) <=
            6) {
          return true;
        }
      }
    }
    return false;
  }
}

String _vwapStatusLabel(PineAnchoredVwapStatus status, bool arabic) =>
    switch (status) {
      PineAnchoredVwapStatus.complete =>
        arabic ? 'حجم تداول موثّق' : 'Verified traded volume',
      PineAnchoredVwapStatus.missingVolume =>
        arabic ? 'توقّف عند حجم مفقود' : 'Stopped at missing volume',
      PineAnchoredVwapStatus.missingCandle =>
        arabic ? 'توقّف عند فجوة في الشموع' : 'Stopped at a candle gap',
      PineAnchoredVwapStatus.noTrades =>
        arabic ? 'لا يوجد حجم تداول موجب' : 'No positive traded volume',
      PineAnchoredVwapStatus.limit =>
        arabic ? 'النطاق يتجاوز حد 8192 شمعة' : 'Exceeds the 8,192-bar limit',
      PineAnchoredVwapStatus.badPrice =>
        arabic ? 'سعر غير متاح للحساب' : 'Price unavailable for weighting',
    };
