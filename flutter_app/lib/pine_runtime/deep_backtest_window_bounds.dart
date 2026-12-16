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
