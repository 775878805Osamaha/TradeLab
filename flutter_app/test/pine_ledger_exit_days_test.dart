import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_ledger_exit_days.dart';

void main() {
  int ms(int y, int m, int d) => DateTime.utc(y, m, d).millisecondsSinceEpoch;

  test('exit candle date range is canonical, inclusive and UTC', () {
    final leap = PineLedgerExitDays.parse('٢٠٢٤-٠٢-٢٩', '۲۰۲۴-۰۲-۲۹');
    expect(leap.first, '2024-02-29');
    expect(leap.last, '2024-02-29');
    expect(leap.contains(ms(2024, 2, 29) - 1), isFalse);
    expect(leap.contains(ms(2024, 2, 29)), isTrue);
    expect(leap.contains(ms(2024, 3, 1) - 1), isTrue);
    expect(leap.contains(ms(2024, 3, 1)), isFalse);
  });
  test('open endpoints and reset include only exact bounds', () {
    expect(PineLedgerExitDays.parse('', '').restricted, isFalse);
    expect(PineLedgerExitDays.parse('', '2025-12-01').contains(0), isTrue);
    expect(PineLedgerExitDays.parse('2025-12-01', '')
        .contains(ms(2025, 12, 1) - 1), isFalse);
    expect(PineLedgerExitDays.parse('', '9999-12-31')
        .contains(ms(10000, 1, 1) - 1), isTrue);
  });
  test('malformed, impossible, and reversed dates are rejected', () {
    for (final date in ['0000-01-01', '2025-02-29', '2025-00-01',
      '2025-13-01', '2025-12-32', '2025-1-01', '2025-11-31',
      '2025-01-01Z', '2025-01-01T00:00']) {
      expect(() => PineLedgerExitDays.parse(date, ''), throwsFormatException,
          reason: date);
    }
    expect(() => PineLedgerExitDays.parse('2025-12-02', '2025-12-01'),
        throwsFormatException);
  });
}
