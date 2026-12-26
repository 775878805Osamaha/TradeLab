/// Convert Arabic-Indic and extended Arabic-Indic input without accepting
/// grouping separators, which could silently change a price's magnitude.
String normalizeChartCoordinateInput(String input) {
  final out = StringBuffer();
  for (final code in input.codeUnits) {
    if (code >= 0x0660 && code <= 0x0669) {
      out.writeCharCode(0x30 + code - 0x0660);
    } else if (code >= 0x06f0 && code <= 0x06f9) {
      out.writeCharCode(0x30 + code - 0x06f0);
    } else {
      out.writeCharCode(code == 0x066b ? 0x2e : code);
    }
  }
  return out.toString().trim();
}

int? parseChartCandleOrdinal(String raw, int revealedCount) {
  final normalized = normalizeChartCoordinateInput(raw);
  if (!RegExp(r'^[0-9]+$').hasMatch(normalized)) return null;
  final value = int.tryParse(normalized);
  return value != null && value >= 1 && value <= revealedCount ? value : null;
}

double? parseChartCoordinatePrice(String raw) {
  final normalized = normalizeChartCoordinateInput(raw);
  if (!RegExp(r'^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$')
      .hasMatch(normalized))
    return null;
  final value = double.tryParse(normalized);
  return value != null && value.isFinite && value > 0 ? value : null;
}
