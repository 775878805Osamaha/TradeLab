/// Editor hints for unambiguous literal declarations. The Pine engine still
/// validates the source, constraints, and overrides; this is not a parser.
enum PineLiteralInputKind { integer, decimal, flag, text, priceSource }

const pinePriceInputChoices = [
  'open',
  'high',
  'low',
  'close',
  'hl2',
  'hlc3',
  'ohlc4',
  'hlcc4',
];

class PineLiteralInput {
  const PineLiteralInput(this.title, this.site, this.kind, this.defaultValue);

  final String title, site;
  final PineLiteralInputKind kind;
  final Object defaultValue;

  bool accepts(Object? value) => switch (kind) {
        PineLiteralInputKind.integer => value is int,
        PineLiteralInputKind.decimal => value is num && value.isFinite,
        PineLiteralInputKind.flag => value is bool,
        PineLiteralInputKind.text => value is String,
        PineLiteralInputKind.priceSource =>
          pinePriceInputChoices.contains(value),
      };

  Object? parseField(String value) => switch (kind) {
        PineLiteralInputKind.integer =>
          _integer.hasMatch(value.trim()) ? int.tryParse(value.trim()) : null,
        PineLiteralInputKind.decimal =>
          _number.hasMatch(value.trim()) ? _finiteDouble(value.trim()) : null,
        PineLiteralInputKind.flag => null,
        PineLiteralInputKind.text => value,
        PineLiteralInputKind.priceSource =>
          pinePriceInputChoices.contains(value) ? value : null,
      };
}

final _integer = RegExp(r'^[+-]?[0-9]+$');
final _number = RegExp(r'^[+-]?(?:[0-9]+(?:\.[0-9]+)?)(?:[eE][+-]?[0-9]+)?$');
double? _finiteDouble(String raw) {
  final result = double.tryParse(raw);
  return result != null && result.isFinite ? result : null;
}

final _declaration = RegExp(
  r'''^(?:(?:int|float|bool|string)[ \t]+)?[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]*(input(?:\.(int|float|bool|string|source))?)\([ \t]*([^,"'\\()\[\]\r\n]{1,48}|"[^"\\\r\n]{0,256}"|'[^'\\\r\n]{0,256}')[ \t]*,[ \t]*("[^"\\\x00-\x1f]{1,96}"|'[^'\\\x00-\x1f]{1,96}')[ \t]*\)[ \t]*(?://.*)?$''',
);
final _string = RegExp(r'''^(?:"[^"\\\x00-\x1f]*"|'[^'\\\x00-\x1f]*')$''');

List<PineLiteralInput> discoverPineLiteralInputs(String source) {
  // No partial discovery on an oversized source. Check both quote styles even
  // across comments/unsupported calls; false negatives retain manual editing.
  if (source.length > 65536) return const [];
  final lines = source.split('\n');
  final result = <PineLiteralInput>[];
  for (var i = 0; i < lines.length && result.length < 32; i++) {
    final line = lines[i].trimRight();
    final match = _declaration.firstMatch(line);
    if (match == null) continue;
    final quoted = match[4]!;
    final title = quoted.substring(1, quoted.length - 1);
    if (title.trim().isEmpty ||
        '"$title"'.allMatches(source).length +
                "'$title'".allMatches(source).length !=
            1) {
      continue;
    }
    final raw = match[3]!.trim();
    final kind = switch (match[2]) {
      'int' => PineLiteralInputKind.integer,
      'float' => PineLiteralInputKind.decimal,
      'bool' => PineLiteralInputKind.flag,
      'string' => PineLiteralInputKind.text,
      'source' => PineLiteralInputKind.priceSource,
      _ when pinePriceInputChoices.contains(raw) =>
        PineLiteralInputKind.priceSource,
      _ when raw == 'true' || raw == 'false' => PineLiteralInputKind.flag,
      _ when _integer.hasMatch(raw) => PineLiteralInputKind.integer,
      _ when _number.hasMatch(raw) => PineLiteralInputKind.decimal,
      _ => PineLiteralInputKind.text,
    };
    final Object? value = switch (kind) {
      PineLiteralInputKind.integer =>
        _integer.hasMatch(raw) ? int.tryParse(raw) : null,
      PineLiteralInputKind.decimal =>
        _number.hasMatch(raw) ? _finiteDouble(raw) : null,
      PineLiteralInputKind.flag => switch (raw) {
          'true' => true,
          'false' => false,
          _ => null,
        },
      PineLiteralInputKind.priceSource =>
        pinePriceInputChoices.contains(raw) ? raw : null,
      PineLiteralInputKind.text =>
        _string.hasMatch(raw) ? raw.substring(1, raw.length - 1) : null,
    };
    if (value != null) {
      result.add(
        PineLiteralInput(
          title,
          '${i + 1}:${line.indexOf(match[1]!, line.indexOf('=')) + 1}',
          kind,
          value,
        ),
      );
    }
  }
  return List.unmodifiable(result);
}
