import 'dart:collection';

/// Rolling finite extrema for price studies. Each input enters and leaves
/// each monotonic deque at most once, independently of the window length.
class ChartRollingExtrema {
  ChartRollingExtrema(this.length) {
    if (length < 1) throw ArgumentError.value(length, 'length');
  }
  final int length;
  final _high = ListQueue<({int index, double value})>();
  final _low = ListQueue<({int index, double value})>();
  final _invalid = ListQueue<int>();
  int _index = -1;

  ({double high, double low})? add(double high, double low) {
    final index = ++_index;
    final expired = index - length;
    while (_high.isNotEmpty && _high.first.index <= expired) { _high.removeFirst(); }
    while (_low.isNotEmpty && _low.first.index <= expired) { _low.removeFirst(); }
    while (_invalid.isNotEmpty && _invalid.first <= expired) { _invalid.removeFirst(); }
    if (!high.isFinite || !low.isFinite || high < low) {
      _invalid.addLast(index);
    } else {
      while (_high.isNotEmpty && _high.last.value <= high) { _high.removeLast(); }
      while (_low.isNotEmpty && _low.last.value >= low) { _low.removeLast(); }
      _high.addLast((index: index, value: high));
      _low.addLast((index: index, value: low));
    }
    if (index < length - 1 || _invalid.isNotEmpty ||
        _high.isEmpty || _low.isEmpty) return null;
    return (high: _high.first.value, low: _low.first.value);
  }
}
