import 'dart:collection';

/// Synthetic close-only line tied to a single confirmed source event.
final class PriceBreakLine {
  const PriceBreakLine(
    this.open,
    this.close,
    this.sourceOrdinal,
    this.sourceCloseUtcMs, {
    this.segment = 0,
  });

  final int segment;

  final double open, close;
  final int sourceOrdinal, sourceCloseUtcMs;
  bool get rising => close > open;
  double get high => rising ? close : open;
  double get low => rising ? open : close;
}

/// Projects confirmed closes. Bounds compare previously emitted lines, not
/// skipped source bars. Equal levels never emit a line. A reversal begins
/// at the previous line's open; continuation begins at its close.
final class ConfirmedLineBreak {
  ConfirmedLineBreak({required this.lookback, required this.maxLines}) {
    if (lookback < 1 || lookback > maxLookback) {
      throw ArgumentError.value(lookback, 'lookback');
    }
    if (maxLines < 1 || maxLines > maxAllowedLines) {
      throw ArgumentError.value(maxLines, 'maxLines');
    }
  }

  static const maxLookback = 1024;
  static const maxAllowedLines = 100000;
  static const maxUtcMs = 253402300799999;
  final int lookback, maxLines;
  final _maxima = Queue<({int sequence, double value})>();
  final _minima = Queue<({int sequence, double value})>();
  PriceBreakLine? _lastLine;
  double? _seed;
  int? _lastCloseUtc;
  int _sourceEvents = 0, _emittedLines = 0, _segment = 0;

  int get sourceEvents => _sourceEvents;
  int get emittedLines => _emittedLines;

  /// A false confirmation or invalid time/price cannot advance the cursor.
  /// Capacity exhaustion is atomic with respect to both sequencers.
  PriceBreakLine? ingest({
    required int closeUtcMs,
    required double close,
    required bool confirmed,
    bool beginsSegment = false,
  }) {
    final lastUtc = _lastCloseUtc;
    if (!confirmed ||
        closeUtcMs <= 0 ||
        closeUtcMs > maxUtcMs ||
        (lastUtc != null && closeUtcMs <= lastUtc) ||
        !close.isFinite ||
        close <= 0) {
      throw const FormatException('Expected an ordered confirmed market close');
    }
    // A missing interval is not a market move. The first independently
    // admitted close on the far side seeds a fresh path. Retain global source
    // ordinals and line capacity; a gap doesn't make the work or tape smaller.
    if (beginsSegment && lastUtc != null) {
      _segment++;
      _seed = close;
      _lastLine = null;
      _maxima.clear();
      _minima.clear();
      _sourceEvents++;
      _lastCloseUtc = closeUtcMs;
      return null;
    }
    final prior = _lastLine;
    final seed = _seed;
    PriceBreakLine? line;
    if (prior == null && seed != null && close != seed) {
      line = PriceBreakLine(
        seed,
        close,
        _sourceEvents,
        closeUtcMs,
        segment: _segment,
      );
    } else if (prior != null) {
      final direction = close > _maxima.first.value
          ? true
          : close < _minima.first.value
          ? false
          : null;
      if (direction != null) {
        final open = direction == prior.rising ? prior.close : prior.open;
        line = PriceBreakLine(
          open,
          close,
          _sourceEvents,
          closeUtcMs,
          segment: _segment,
        );
      }
    }
    if (line != null && _emittedLines == maxLines) {
      throw const FormatException('Line break display capacity exceeded');
    }
    _seed ??= close;
    _sourceEvents++;
    _lastCloseUtc = closeUtcMs;
    if (line != null) {
      _lastLine = line;
      final sequence = _emittedLines++;
      final oldest = sequence - lookback + 1;
      while (_maxima.isNotEmpty && _maxima.first.sequence < oldest) {
        _maxima.removeFirst();
      }
      while (_minima.isNotEmpty && _minima.first.sequence < oldest) {
        _minima.removeFirst();
      }
      while (_maxima.isNotEmpty && _maxima.last.value <= line.high) {
        _maxima.removeLast();
      }
      while (_minima.isNotEmpty && _minima.last.value >= line.low) {
        _minima.removeLast();
      }
      _maxima.addLast((sequence: sequence, value: line.high));
      _minima.addLast((sequence: sequence, value: line.low));
    }
    return line;
  }
}
