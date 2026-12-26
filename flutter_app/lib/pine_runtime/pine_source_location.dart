/// Parses human-entered, one-based Pine coordinates. A bare line retains
/// the existing line-start shortcut. No normalization changes the source.
({int line, int column})? parsePineSourceLocation(String input) {
  if (input.length > 48) return null;
  final normalized = String.fromCharCodes(input.trim().runes.map((digit) {
    if (digit >= 0x660 && digit <= 0x669) return digit - 0x630;
    if (digit >= 0x6f0 && digit <= 0x6f9) return digit - 0x6c0;
    return digit;
  }));
  final match = RegExp(r'^([0-9]+)(?: *: *([0-9]+))?$').firstMatch(normalized);
  if (match == null || match.end != normalized.length) return null;
  final line = int.tryParse(match[1]!);
  final column = int.tryParse(match[2] ?? '1');
  return line != null && line > 0 && column != null && column > 0
      ? (line: line, column: column)
      : null;
}
