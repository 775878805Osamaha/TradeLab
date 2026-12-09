/// Presentation only: changing this preference never changes provider UTC
/// timestamps, display timezone, candle selection or the Replay cursor.
enum ChartClockFormat {
  automatic('افتراضي'),
  twelveHour('12 ساعة'),
  twentyFourHour('24 ساعة');

  const ChartClockFormat(this.label);
  final String label;

  String format(
    DateTime date, {
    required bool automatic24Hour,
    bool seconds = false,
    bool milliseconds = false,
  }) {
    String two(int n) => n.toString().padLeft(2, '0');
    final use24Hour =
        this == twentyFourHour || (this == automatic && automatic24Hour);
    final hour = use24Hour ? date.hour : (date.hour + 11) % 12 + 1;
    final clock = StringBuffer('${two(hour)}:${two(date.minute)}');
    if (seconds || milliseconds) clock.write(':${two(date.second)}');
    if (milliseconds) {
      clock.write('.${date.millisecond.toString().padLeft(3, '0')}');
    }
    if (!use24Hour) clock.write(date.hour < 12 ? ' AM' : ' PM');
    return clock.toString();
  }
}
