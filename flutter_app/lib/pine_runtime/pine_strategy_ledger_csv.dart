/// Local spreadsheet export of an already verified and filtered ledger page.
/// Exact decimal fields are not converted to binary floating point. Candle
/// times identify source opens; this module does not infer fill timestamps.
abstract final class PineStrategyLedgerCsv {
  static const _closed = [
    'trade_no', 'direction', 'entry_order_id', 'exit_order_id',
    'entry_candle_open_utc', 'exit_candle_open_utc', 'quantity',
    'entry_price', 'exit_price', 'entry_fee', 'exit_fee', 'net_realized',
  ];
  static const _fills = [
    'fill_no', 'order_id', 'side', 'action', 'fill_candle_open_utc',
    'recorded_phase', 'quantity', 'price', 'fee',
  ];
  static final _decimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$');
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]');
  static final _formula = RegExp(r'^[=+\-@＝＋－＠]');

  static String page({
    required bool closedTrades,
    required Iterable<({int rowNumber, Map<String, Object?> receipt})> rows,
    required List<int> candleOpenUtcMs,
  }) {
    final result = StringBuffer()
      ..write((closedTrades ? _closed : _fills).join(','))
      ..write('\r\n');
    for (final row in rows) {
      final r = row.receipt;
      final fields = closedTrades
          ? [
              '${row.rowNumber}', _word(r['direction']), _word(r['entry_id']),
              _word(r['exit_id']), _utc(r['entry_bar'], candleOpenUtcMs),
              _utc(r['exit_bar'], candleOpenUtcMs), _number(r['quantity']),
              _number(r['entry_price']), _number(r['exit_price']),
              _number(r['entry_fee']), _number(r['exit_fee']),
              _number(r['net_profit']),
            ]
          : [
              '${row.rowNumber}', _word(r['order_id']), _word(r['side']),
              _word(r['action']), _utc(r['filled_bar'], candleOpenUtcMs),
              _word(r['phase']), _number(r['quantity']), _number(r['price']),
              _number(r['fee']),
            ];
      result..write(fields.join(','))..write('\r\n');
    }
    return result.toString();
  }

  static String _word(Object? raw) {
    if (raw is! String || raw.isEmpty) return '';
    final normalized = raw.replaceAll(_control, ' ');
    final safe = _formula.hasMatch(normalized.trimLeft()) ? "'$normalized" : normalized;
    return '"${safe.replaceAll('"', '""')}"';
  }

  static String _number(Object? raw) {
    if (raw is! String) return '';
    final match = _decimal.firstMatch(raw);
    return match != null && match.end == raw.length ? raw : '';
  }

  static String _utc(Object? index, List<int> candleOpenUtcMs) {
    if (index is! int || index < 0 || index >= candleOpenUtcMs.length) {
      throw const FormatException('Ledger row is outside the verified candle prefix');
    }
    return DateTime.fromMillisecondsSinceEpoch(candleOpenUtcMs[index], isUtc: true)
        .toIso8601String();
  }
}
