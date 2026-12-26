part of 'pine_viewport_gesture_pane.dart';

/// Only the qualified public Binance Spot chart may supply this scope.
typedef PineViewportBookmarkScope = ({
  String provider,
  String symbol,
  String timeframe
});

class PineViewportBookmarkStore {
  const PineViewportBookmarkStore();
  static const _storage = FlutterSecureStorage();

  static String key(PineViewportBookmarkScope scope) {
    if (scope.provider != 'BINANCE_SPOT' ||
        !RegExp(r'^[A-Z0-9]{2,24}$').hasMatch(scope.symbol) ||
        !RegExp(r'^[1-9][0-9]{0,3}[mhdwDWM]$').hasMatch(scope.timeframe)) {
      throw const FormatException('Invalid view scope');
    }
    return 'tradelab-preview-viewport-v1:${scope.provider}:${scope.symbol}:${scope.timeframe}';
  }

  Future<String?> read(PineViewportBookmarkScope scope) =>
      SecureRecordQueue.run(key(scope), () => _storage.read(key: key(scope)));

  Future<void> write(PineViewportBookmarkScope scope, String raw) =>
      SecureRecordQueue.run(key(scope), () async {
        PineViewportBookmark.decode(scope, raw);
        final prior = await _storage.read(key: key(scope));
        if (prior != null) PineViewportBookmark.decode(scope, prior);
        if (prior != raw) await _storage.write(key: key(scope), value: raw);
      });

  Future<void> delete(PineViewportBookmarkScope scope) =>
      SecureRecordQueue.run(key(scope), () async {
        final prior = await _storage.read(key: key(scope));
        if (prior == null) return;
        PineViewportBookmark.decode(scope, prior);
        await _storage.delete(key: key(scope));
      });
}

/// One scoped display view. Version 1 carried only time geometry. Version 2
/// adds the chosen price mode and optional manual display bounds; it contains
/// no source candles, series ordinals, Replay state or account fields.
final class PineViewportBookmark {
  const PineViewportBookmark._(
      this.openUtcMs, this.spacing, this.xFraction, this.priceAxis);
  final PineViewportPriceBookmark? priceAxis;
  final int openUtcMs;
  final double spacing, xFraction;
  static const _maxOpen = 253402300799999; // UTC year 9999.

  static bool _valid(int open, double spacing, double x) =>
      open >= 0 &&
      open <= _maxOpen &&
      spacing.isFinite &&
      spacing >= ChartViewport.minBarWidth &&
      spacing <= ChartViewport.maxBarWidth &&
      x.isFinite &&
      x >= 0 &&
      x < 1;

  static PineViewportBookmark? capture(
      ChartViewport viewport, List<int> times, double width,
      {PineViewportPriceBookmark? priceAxis}) {
    if (times.isEmpty || !width.isFinite || width <= 0) return null;
    final point = ChartCrosshairSnap.resolve(
      viewport: viewport,
      touchX: width / 2,
      plotWidth: width,
      candleCount: times.length,
      stickToVisible: true,
    );
    final index = point.index;
    if (index == null) return null;
    final x = point.x / width;
    final time = times[index];
    return _valid(time, viewport.barWidth, x)
        ? PineViewportBookmark._(time, viewport.barWidth, x, priceAxis)
        : null;
  }

  String encode(PineViewportBookmarkScope scope) => jsonEncode({
        'version': priceAxis == null ? 1 : 2,
        'scope': PineViewportBookmarkStore.key(scope),
        'openUtcMs': openUtcMs,
        'spacing': spacing,
        'xFraction': xFraction,
        if (priceAxis case final axis?) 'priceAxis': axis._encode(),
      });

  static PineViewportBookmark decode(
      PineViewportBookmarkScope scope, String raw) {
    if (raw.length > 512) {
      throw const FormatException('View bookmark too large');
    }
    final row = jsonDecode(raw);
    if (row is! Map<String, dynamic> ||
        row['version'] is! int ||
        !((row['version'] == 1 && row.length == 5 && raw.length <= 320) ||
          (row['version'] == 2 && row.length == 6 &&
              row.containsKey('priceAxis'))) ||
        row['scope'] != PineViewportBookmarkStore.key(scope) ||
        row['openUtcMs'] is! int ||
        row['spacing'] is! num ||
        row['xFraction'] is! num) {
      throw const FormatException('Invalid view bookmark');
    }
    final open = row['openUtcMs'] as int;
    final width = (row['spacing'] as num).toDouble();
    final x = (row['xFraction'] as num).toDouble();
    if (!_valid(open, width, x))
      throw const FormatException('Invalid view bookmark values');
    final axis = row['version'] == 2
        ? PineViewportPriceBookmark._decode(row['priceAxis'])
        : null;
    return PineViewportBookmark._(open, width, x, axis);
  }

  ChartViewport? resolve(ChartViewport seed, List<int> times, double width) {
    if (!width.isFinite || width <= 0) return null;
    final index = PineWitnessTrend._indexOfTime(times, openUtcMs);
    if (index == null) return null;
    final base =
        ChartViewport(barWidth: spacing, rightMarginBars: seed.rightMarginBars);
    final target = xFraction * width;
    final result = base.pan(
      deltaX: target -
          base.chartX(
              index: index, candleCount: times.length, plotWidth: width),
      plotWidth: width,
      candleCount: times.length,
      retainLeadingHistory: true,
    );
    final observed = result.chartX(
        index: index, candleCount: times.length, plotWidth: width);
    // Never accept a clamped approximation as the requested bookmark.
    return (observed - target).abs() <= .5 ? result : null;
  }
}

/// Price-axis settings only. The manual bounds are display-domain values,
/// never prices sourced into orders, studies, or the candle series.
final class PineViewportPriceBookmark {
  const PineViewportPriceBookmark._(
      this.logarithmic, this.inverted, this._bounds);
  final bool logarithmic, inverted;
  final (double, double)? _bounds;

  static bool _validRange(double low, double high, bool log) =>
      low.isFinite && high.isFinite && high > low &&
      (log
          ? low > 0 && math.log(high) > math.log(low)
          : (high - low).isFinite);

  factory PineViewportPriceBookmark.capture({
    required bool logarithmic,
    required bool inverted,
    ChartPriceScale? manual,
  }) {
    if (manual == null) {
      return PineViewportPriceBookmark._(logarithmic, inverted, null);
    }
    final low = manual.minimum, high = manual.maximum;
    if (manual.referenceMode != ChartPriceReferenceMode.price ||
        !_validRange(low, high, manual.logarithmic)) {
      throw const FormatException('Invalid manual price range');
    }
    return PineViewportPriceBookmark._(
        manual.logarithmic, manual.inverted, (low, high));
  }

  Map<String, Object?> _encode() => {
    'logarithmic': logarithmic,
    'inverted': inverted,
    if (_bounds case final bounds?) ...{
      'minimum': bounds.$1,
      'maximum': bounds.$2,
    },
  };

  static PineViewportPriceBookmark _decode(Object? data) {
    if (data is! Map<String, dynamic> || data['logarithmic'] is! bool ||
        data['inverted'] is! bool) {
      throw const FormatException('Invalid price axis');
    }
    final log = data['logarithmic'] as bool;
    final invert = data['inverted'] as bool;
    if (data.length == 2) {
      return PineViewportPriceBookmark._(log, invert, null);
    }
    if (data.length != 4 || data['minimum'] is! num ||
        data['maximum'] is! num) {
      throw const FormatException('Invalid manual price axis');
    }
    final low = (data['minimum'] as num).toDouble();
    final high = (data['maximum'] as num).toDouble();
    if (!_validRange(low, high, log)) {
      throw const FormatException('Invalid manual price range');
    }
    return PineViewportPriceBookmark._(log, invert, (low, high));
  }

  ChartPriceScale? manualScale(double height) {
    final bounds = _bounds;
    if (bounds == null || !height.isFinite || height <= 0) return null;
    return ChartPriceScale(bounds.$1, bounds.$2, height,
        logarithmic: logarithmic, inverted: inverted);
  }
}

enum _ViewBookmarkCommand { save, restore, clear }
