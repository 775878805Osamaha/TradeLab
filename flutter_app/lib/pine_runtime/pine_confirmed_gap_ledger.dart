import 'dart:collection';

typedef PineConfirmedGap = ({int priorCloseUtcMs, int nextOpenUtcMs});

/// Display-only evidence from admitted source boundaries; no missing bars or
/// cause are inferred. Keeps only the latest bounded sample.
final class PineConfirmedGapLedger {
  const PineConfirmedGapLedger._(this.count, this.recent);

  static const displayLimit = 24;

  final int count;
  final List<PineConfirmedGap> recent;
}

final class PineConfirmedGapRecorder {
  final _recent = Queue<PineConfirmedGap>();
  int _count = 0;

  void observe(int priorCloseUtcMs, int nextOpenUtcMs) {
    if (nextOpenUtcMs <= priorCloseUtcMs) return;
    _count++;
    _recent.addLast((
      priorCloseUtcMs: priorCloseUtcMs,
      nextOpenUtcMs: nextOpenUtcMs,
    ));
    if (_recent.length > PineConfirmedGapLedger.displayLimit) {
      _recent.removeFirst();
    }
  }

  PineConfirmedGapLedger seal() =>
      PineConfirmedGapLedger._(_count, List.unmodifiable(_recent));
}
