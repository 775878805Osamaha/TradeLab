/// Inclusive civil UTC dates for exact recorded exit-candle opens.
/// This does not infer an intrabar execution timestamp.
final class PineLedgerExitDays {
  const PineLedgerExitDays._(this.first, this.last,
      this._startInclusive, this._endExclusive);
  const PineLedgerExitDays.all() : this._(null, null, null, null);

  final String? first;
  final String? last;
  final int? _startInclusive;
  final int? _endExclusive;

  bool get restricted => first != null || last != null;

  static final _syntax = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$');

  static ({String label, int utcMs})? _read(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length != 10) throw const FormatException('Use YYYY-MM-DD');
    final normalized = String.fromCharCodes(trimmed.runes.map((cp) =>
        cp >= 0x660 && cp <= 0x669 ? cp - 0x630 :
        cp >= 0x6f0 && cp <= 0x6f9 ? cp - 0x6c0 : cp));
    final parsed = _syntax.firstMatch(normalized);
    if (parsed == null) throw const FormatException('Use YYYY-MM-DD');
    final y = int.parse(parsed[1]!), m = int.parse(parsed[2]!),
        d = int.parse(parsed[3]!);
    final utc = DateTime.utc(y, m, d);
    if (y < 1 || utc.year != y || utc.month != m || utc.day != d) {
      throw const FormatException('Invalid UTC calendar date');
    }
    return (label: normalized, utcMs: utc.millisecondsSinceEpoch);
  }

  factory PineLedgerExitDays.parse(String from, String through) {
    final left = _read(from), right = _read(through);
    if (left != null && right != null && left.utcMs > right.utcMs) {
      throw const FormatException('Reversed UTC date range');
    }
    return PineLedgerExitDays._(left?.label, right?.label, left?.utcMs,
        right == null ? null : right.utcMs + Duration.millisecondsPerDay);
  }

  bool contains(int candleOpenUtcMs) =>
      (_startInclusive == null || candleOpenUtcMs >= _startInclusive) &&
      (_endExclusive == null || candleOpenUtcMs < _endExclusive);
}
