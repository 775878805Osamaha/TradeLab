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
      _storage.read(key: key(scope));
  Future<void> write(PineViewportBookmarkScope scope, String raw) =>
      _storage.write(key: key(scope), value: raw);
  Future<void> delete(PineViewportBookmarkScope scope) =>
      _storage.delete(key: key(scope));
}

/// A timestamp and horizontal chart preferences only. No bar ordinal,
/// account details, market prices, Replay settings or credential fields.
final class PineViewportBookmark {
  const PineViewportBookmark._(this.openUtcMs, this.spacing, this.xFraction);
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
      ChartViewport viewport, List<int> times, double width) {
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
        ? PineViewportBookmark._(time, viewport.barWidth, x)
        : null;
  }

  String encode(PineViewportBookmarkScope scope) => jsonEncode({
        'version': 1,
        'scope': PineViewportBookmarkStore.key(scope),
        'openUtcMs': openUtcMs,
        'spacing': spacing,
        'xFraction': xFraction,
      });

  static PineViewportBookmark decode(
      PineViewportBookmarkScope scope, String raw) {
    if (raw.length > 320)
      throw const FormatException('View bookmark too large');
    final row = jsonDecode(raw);
    if (row is! Map<String, dynamic> ||
        row.length != 5 ||
        row['version'] != 1 ||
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
    return PineViewportBookmark._(open, width, x);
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

enum _ViewBookmarkCommand { save, restore, clear }
