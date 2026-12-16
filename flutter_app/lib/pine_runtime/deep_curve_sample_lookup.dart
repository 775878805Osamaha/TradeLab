/// Match existing receipt timestamps only. This deliberately does not parse a
/// new date or choose a nearby sample when an exact observation is missing.
typedef DeepCurveSampleLookup = ({List<int> indices, int count, int? exact});

DeepCurveSampleLookup deepCurveSampleLookup(List<int> timestamps, String raw) {
  const limit = 16;
  const maxUtc = 253402300799999;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.length > 32) return (indices: const [], count: 0, exact: null);
  var query = String.fromCharCodes(trimmed.runes.map((cp) =>
      cp >= 0x660 && cp <= 0x669 ? cp - 0x630 :
      cp >= 0x6f0 && cp <= 0x6f9 ? cp - 0x6c0 : cp));
  query = query.replaceFirst(RegExp(r'\s+utc$'), 'z');
  if (query.length > 10 && query[10] == ' ') {
    query = query.replaceRange(10, 11, 't');
  }
  final rows = <int>[];
  var count = 0;
  int? exact;
  var exactCount = 0;
  for (var i = 0; i < timestamps.length; i++) {
    final open = timestamps[i];
    if (open < 0 || open > maxUtc) continue;
    final iso = DateTime.fromMillisecondsSinceEpoch(open, isUtc: true)
        .toIso8601String().toLowerCase();
    final short = iso.endsWith('.000z')
        ? '${iso.substring(0, iso.length - 5)}z' : iso;
    if (query == iso || query == short) {
      exact = i;
      exactCount++;
    }
    if (iso.startsWith(query) || short.startsWith(query)) {
      count++;
      if (rows.length < limit) rows.add(i);
    }
  }
  return (indices: List.unmodifiable(rows), count: count,
      exact: exactCount == 1 ? exact : null);
}
