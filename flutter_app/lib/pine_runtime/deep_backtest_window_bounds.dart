// Candle-grid arithmetic only. This neither reads nor authenticates candles.
typedef DeepBacktestWindowBounds = ({
  int requested,
  int insideMount,
  int outsideMount,
});

DeepBacktestWindowBounds? deepBacktestWindowBounds({
  required DateTime start,
  required DateTime end,
  required DateTime firstMounted,
  required DateTime endMounted,
  required Duration interval,
}) {
  final stride = interval.inMilliseconds;
  if (stride <= 0 ||
      interval.inMicroseconds % 1000 != 0 ||
      [
        start,
        end,
        firstMounted,
        endMounted,
      ].any((value) => !value.isUtc || value.microsecond != 0)) {
    return null;
  }
  final low = start.difference(firstMounted).inMilliseconds;
  final high = end.difference(firstMounted).inMilliseconds;
  final mounted = endMounted.difference(firstMounted).inMilliseconds;
  if (low >= high ||
      mounted <= 0 ||
      low % stride != 0 ||
      high % stride != 0 ||
      mounted % stride != 0) {
    return null;
  }
  final overlapStart = low < 0 ? 0 : low;
  final overlapEnd = high > mounted ? mounted : high;
  final insideMount = overlapEnd <= overlapStart
      ? 0
      : (overlapEnd - overlapStart) ~/ stride;
  final requested = (high - low) ~/ stride;
  return (
    requested: requested,
    insideMount: insideMount,
    outsideMount: requested - insideMount,
  );
}

/// Returns the exact, strictly smaller overlap with local mount bounds only
/// if the existing run budget and UTC-minute editor can represent it.
/// Does not assert that the archive rows have been verified by the worker.
({DateTime start, DateTime end})? deepBacktestSelectableMountedOverlap({
  required DateTime start,
  required DateTime end,
  required DateTime firstMounted,
  required DateTime endMounted,
  required Duration interval,
  required int maxRunBars,
}) {
  final bounds = deepBacktestWindowBounds(
    start: start,
    end: end,
    firstMounted: firstMounted,
    endMounted: endMounted,
    interval: interval,
  );
  if (bounds == null ||
      bounds.outsideMount == 0 ||
      bounds.insideMount == 0 ||
      bounds.insideMount > maxRunBars) {
    return null;
  }
  final clipped = (
    start: start.isBefore(firstMounted) ? firstMounted : start,
    end: end.isAfter(endMounted) ? endMounted : end,
  );
  bool utcMinute(DateTime value) =>
      value.isUtc &&
      value.year >= 1900 &&
      value.year <= 9999 &&
      value.second == 0 &&
      value.millisecond == 0 &&
      value.microsecond == 0;
  return utcMinute(clipped.start) && utcMinute(clipped.end) ? clipped : null;
}
