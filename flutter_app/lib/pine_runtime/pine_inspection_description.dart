/// An accessible description of the candle the compact legend actually paints.
String pineInspectionDescription({
  required bool arabic,
  required int index,
  required int revealedCount,
  required List<int> revealedOpenUtcMs,
  required bool inspected,
  required String open,
  required String high,
  required String low,
  required String close,
}) {
  final stamp =
      index >= 0 && index < revealedCount && index < revealedOpenUtcMs.length
          ? revealedOpenUtcMs[index]
          : null;
  final utc = stamp != null && stamp >= 0 && stamp <= 253402300799999
      ? DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true)
          .toIso8601String()
      : null;
  return arabic
      ? '${inspected ? 'الشمعة المحددة' : 'أحدث شمعة متاحة'}، '
          '${utc ?? 'لا يوجد توقيت موثق'}، '
          'افتتاح $open، أعلى $high، أدنى $low، إغلاق $close'
      : '${inspected ? 'Inspected candle' : 'Latest available candle'}, '
          '${utc ?? 'UTC timestamp unavailable'}, '
          'open $open, high $high, low $low, close $close';
}
