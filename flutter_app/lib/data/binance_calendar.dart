/// UTC calendar boundaries for Binance spot klines. Do not use for cTrader
/// sessions: their open and close times depend on the broker.
class BinanceCalendar {
  const BinanceCalendar._();
  static const _day = Duration.millisecondsPerDay;

  static int? windowMs(String frame) => switch (frame) {
    '1D' => _day,
    '1W' => 7 * _day,
    '1M' => 31 * _day, // Request window only, never used as a close.
    _ => null,
  };

  static int? closeExclusive(int start, String frame) {
    if (start <= 0 ||
        start % _day != 0 ||
        start > 8640000000000000 - 31 * _day) {
      return null;
    }
    final day = DateTime.fromMillisecondsSinceEpoch(start, isUtc: true);
    return switch (frame) {
      '1D' => start + _day,
      '1W' when day.weekday == DateTime.monday => start + 7 * _day,
      '1M' when day.day == 1 => DateTime.utc(
        day.year,
        day.month + 1,
      ).millisecondsSinceEpoch,
      _ => null,
    };
  }
}
