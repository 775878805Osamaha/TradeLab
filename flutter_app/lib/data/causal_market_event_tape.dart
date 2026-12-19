/// Identity of one rendered event in one market projection. Source ordinal
/// is positional within the authenticated window, not inferred from UTC.
typedef MarketEventAddress = ({
  Object projection,
  int sourceOrdinal,
  int sourceUtcMs,
  int intraSourceOrdinal,
});

/// Reversible mapping between market events and synthetic chart primitives.
/// Verdicts are exact: no nearest-price, nearest-time or duplicate coalescing.
final class CausalMarketEventTape<S, E> {
  CausalMarketEventTape({
    required Iterable<S> source,
    required Iterable<E> events,
    required int Function(S) timestampOfSource,
    required int Function(E) sourceOrdinalOf,
    required int Function(E) sourceUtcOf,
  })  : source = List<S>.unmodifiable(source.take(maxItems + 1)),
        events = List<E>.unmodifiable(events.take(maxItems + 1)) {
    if (this.source.length > maxItems || this.events.length > maxItems) {
      throw const FormatException('Synthetic event tape exceeds capacity');
    }
    var lastTime = -1;
    final times = <int>[];
    for (final market in this.source) {
      final utc = timestampOfSource(market);
      if (utc < lastTime || utc < 0 || utc > maxUtcMs) {
        throw const FormatException(
            'Market event tape source is not chronological');
      }
      times.add(utc);
      lastTime = utc;
    }
    var prior = -1;
    var within = 0;
    final addresses = <MarketEventAddress>[];
    for (final event in this.events) {
      final ordinal = sourceOrdinalOf(event);
      final utc = sourceUtcOf(event);
      if (ordinal < 0 ||
          ordinal >= times.length ||
          ordinal < prior ||
          utc != times[ordinal]) {
        throw const FormatException(
            'Synthetic event has no exact market witness');
      }
      within = ordinal == prior ? within + 1 : 0;
      addresses.add((
        projection: _projection,
        sourceOrdinal: ordinal,
        sourceUtcMs: utc,
        intraSourceOrdinal: within
      ));
      prior = ordinal;
    }
    _addresses = List.unmodifiable(addresses);
  }

  static const maxItems = 100000;
  static const maxUtcMs = 253402300799999;
  final List<S> source;
  final List<E> events;
  final Object _projection = Object();
  late final List<MarketEventAddress> _addresses;

  int _lowerBound(int sourceOrdinal) {
    var left = 0, right = _addresses.length;
    while (left < right) {
      final mid = left + (right - left) ~/ 2;
      if (_addresses[mid].sourceOrdinal < sourceOrdinal) {
        left = mid + 1;
      } else {
        right = mid;
      }
    }
    return left;
  }

  /// Reveal events owned by the first [revealedSourceCount] observations.
  /// Nothing renders for a hidden source event, even at the same millisecond.
  int visibleCount(int revealedSourceCount) {
    RangeError.checkValueInInterval(
        revealedSourceCount, 0, source.length, 'revealedSourceCount');
    return _lowerBound(revealedSourceCount);
  }

  MarketEventAddress? addressAt(int eventIndex,
      {required int revealedSourceCount}) {
    final count = visibleCount(revealedSourceCount);
    return eventIndex < 0 || eventIndex >= count
        ? null
        : _addresses[eventIndex];
  }

  /// Re-anchor in this projection by the complete source key. No old
  /// projection address is silently treated as an address in the new tape.
  MarketEventAddress? addressForSource({
    required int sourceOrdinal,
    required int sourceUtcMs,
    required int intraSourceOrdinal,
    required int revealedSourceCount,
  }) {
    final count = visibleCount(revealedSourceCount);
    if (sourceOrdinal < 0 ||
        sourceOrdinal >= revealedSourceCount ||
        intraSourceOrdinal < 0) return null;
    final start = _lowerBound(sourceOrdinal);
    if (intraSourceOrdinal >= count - start) return null;
    final item = _addresses[start + intraSourceOrdinal];
    return item.sourceOrdinal == sourceOrdinal &&
            item.sourceUtcMs == sourceUtcMs
        ? item
        : null;
  }

  ({int eventIndex, S market, E display})? resolve(MarketEventAddress address,
      {required int revealedSourceCount}) {
    final count = visibleCount(revealedSourceCount);
    if (!identical(address.projection, _projection) ||
        address.sourceOrdinal < 0 ||
        address.sourceOrdinal >= revealedSourceCount ||
        address.intraSourceOrdinal < 0) return null;
    final start = _lowerBound(address.sourceOrdinal);
    if (address.intraSourceOrdinal >= count - start) return null;
    final i = start + address.intraSourceOrdinal;
    if (_addresses[i] != address) return null;
    return (
      eventIndex: i,
      market: source[address.sourceOrdinal],
      display: events[i]
    );
  }
}
