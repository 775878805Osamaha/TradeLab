import 'dart:math' as math;

/// A chart drawing, NOT an order. The historical class name is retained for compatibility. All prices are taken from chart gestures;
/// no position size, commission, account balance or monetary P/L is inferred.
class ChartShortPosition {
  const ChartShortPosition({
    required this.startIndex,
    required this.endIndex,
    required this.entry,
    required this.stop,
    required this.target,
    this.isLong = false,
    this.hidden = false,
  }) : assert(startIndex >= 0),
       assert(endIndex >= startIndex),
       assert(isLong ? stop < entry : stop > entry),
       assert(isLong ? entry < target : entry > target);

  final int startIndex;
  final int endIndex;
  final double entry;
  final double stop;
  final double target;
  final bool isLong;
  final bool hidden;

  double get risk => (stop - entry).abs();
  double get reward => (entry - target).abs();
  double get riskPercent => risk / entry.abs() * 100;
  double get rewardPercent => reward / entry.abs() * 100;
  double get rewardRisk => reward / risk;

  /// A drawing's duration is in real visible bar indices, never screen pixels.
  ChartShortPosition shifted(int olderCount) => ChartShortPosition(
        startIndex: startIndex + olderCount,
        endIndex: endIndex + olderCount,
        entry: entry, stop: stop, target: target, isLong: isLong, hidden: hidden,
      );

  ChartShortPosition reanchored(int start, int end) => ChartShortPosition(
        startIndex: math.min(start, end),
        endIndex: math.max(start, end),
        entry: entry, stop: stop, target: target, isLong: isLong, hidden: hidden,
      );

  ChartShortPosition moved(int bars, double priceDelta) => ChartShortPosition(
        startIndex: startIndex + bars,
        endIndex: endIndex + bars,
        entry: entry + priceDelta,
        stop: stop + priceDelta,
        target: target + priceDelta, isLong: isLong, hidden: hidden,
      );

  /// Returns null if a handle would cross the entry level or a bar boundary.
  /// That keeps the sell tool meaningful without inventing a minimum stop.
  ChartShortPosition? edited({
    double? stop,
    double? entry,
    double? target,
    int? startIndex,
    int? endIndex,
    bool? hidden,
  }) {
    final s = stop ?? this.stop;
    final e = entry ?? this.entry;
    final t = target ?? this.target;
    final from = startIndex ?? this.startIndex;
    final to = endIndex ?? this.endIndex;
    if (![s, e, t].every((v) => v.isFinite && v > 0) ||
        !(isLong ? s < e && e < t : s > e && e > t) || from < 0 || to < from) return null;
    return ChartShortPosition(
      startIndex: from, endIndex: to, entry: e, stop: s, target: t, isLong: isLong,
      hidden: hidden ?? this.hidden,
    );
  }

  bool visibleAt(int revealedCount) =>
      startIndex < revealedCount && endIndex < revealedCount;

  bool renderedAt(int revealedCount) => !hidden && visibleAt(revealedCount);
}

/// Hit testing and drawing share the exact same computed positions.
enum ShortPositionHandle { stop, entry, target, start, end, body }
