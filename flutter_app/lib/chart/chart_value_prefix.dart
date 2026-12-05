import 'dart:collection';

/// Read-only, fixed-length view. Never exposes the retained future suffix
/// after the user rewinds. A previously published view cannot grow.
class ChartValuePrefix<T> extends ListBase<T> {
  ChartValuePrefix(List<T> source, int count)
      : _source = source, _count = count.clamp(0, source.length).toInt();
  final List<T> _source;
  final int _count;
  @override
  int get length => _count;
  @override
  set length(int value) => throw UnsupportedError('Read-only chart values');
  @override
  T operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return _source[index];
  }
  @override
  void operator []=(int index, T value) =>
      throw UnsupportedError('Read-only chart values');
}
