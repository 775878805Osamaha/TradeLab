/// A classic fixed-box Renko projection over caller-verified market events.
///
/// This module has no broker or chart type picker. Its integer prices are in
/// the instrument's tick units; callers must normalize and authenticate each
/// input at the provider boundary. Brick levels are synthetic display
/// coordinates, not execution prices, timestamps or reconstructed ticks.
final class RenkoBrick {
  const RenkoBrick({
    required this.openTicks,
    required this.closeTicks,
    required this.sourceOrdinal,
    required this.sourceUtcMs,
  });

  final int openTicks, closeTicks;

  /// Multiple bricks from the same jump retain the same source event.
  /// The ordinal distinguishes distinct events with the same timestamp.
  final int sourceOrdinal, sourceUtcMs;

  bool get rising => closeTicks > openTicks;
}

final class RenkoCapacityException implements Exception {
  const RenkoCapacityException(this.limit);
  final int limit;

  @override
  String toString() => 'Renko projection exceeds its $limit-brick budget';
}

/// Causal, streaming projector. The first source event is the anchor; there
/// is no OHLC-derived intrabar path, extrapolation, or unfinished brick.
final class FixedTickRenko {
  FixedTickRenko({required this.boxTicks, required this.maxBricks}) {
    if (boxTicks < 1 || boxTicks > maxExactTickValue ~/ 2) {
      throw ArgumentError.value(boxTicks, 'boxTicks');
    }
    if (maxBricks < 1 || maxBricks > maxAllowedBricks) {
      throw ArgumentError.value(maxBricks, 'maxBricks');
    }
  }

  static const maxExactTickValue = 9007199254740991;
  static const maxAllowedBricks = 100000;
  static const maxUtcMs = 253402300799999;

  final int boxTicks, maxBricks;
  int? _close, _lastUtcMs;
  int _direction = 0, _nextOrdinal = 0, _emitted = 0;

  int get sourceEvents => _nextOrdinal;
  int get emittedBricks => _emitted;

  /// Nothing is published or advanced on invalid input or capacity exhaustion.
  /// The data-source worker owns stream paging and its existing row budget.
  List<RenkoBrick> ingest({required int utcMs, required int priceTicks}) {
    final previous = _lastUtcMs;
    if (utcMs < 0 ||
        utcMs > maxUtcMs ||
        (previous != null && utcMs < previous)) {
      throw ArgumentError.value(
          utcMs, 'utcMs', 'Unordered or invalid market event');
    }
    if (priceTicks <= 0 || priceTicks > maxExactTickValue) {
      throw ArgumentError.value(priceTicks, 'priceTicks');
    }
    if (_nextOrdinal >= maxExactTickValue) {
      throw StateError('Renko source ordinal exhausted');
    }
    final previousClose = _close;
    if (previousClose == null) {
      _close = priceTicks;
      _lastUtcMs = utcMs;
      _nextOrdinal++;
      return const [];
    }

    final delta = priceTicks - previousClose;
    final sign = delta.sign;
    final boxes = delta.abs() ~/ boxTicks;
    final reversal = _direction != 0 && sign != _direction;
    final count = boxes - (reversal ? 1 : 0);
    if (count <= 0) {
      _lastUtcMs = utcMs;
      _nextOrdinal++;
      return const [];
    }
    if (count > maxBricks - _emitted) {
      throw RenkoCapacityException(maxBricks);
    }

    final step = sign * boxTicks;
    final open = previousClose + (reversal ? step : 0);
    final result = List<RenkoBrick>.unmodifiable([
      for (var i = 0; i < count; i++)
        RenkoBrick(
          openTicks: open + step * i,
          closeTicks: open + step * (i + 1),
          sourceOrdinal: _nextOrdinal,
          sourceUtcMs: utcMs,
        ),
    ]);
    _close = result.last.closeTicks;
    _direction = sign;
    _lastUtcMs = utcMs;
    _nextOrdinal++;
    _emitted += count;
    return result;
  }
}
