/// A bounded, app-local index run; never a receipt for the full signed lab.
typedef PineEmbeddedIndexReport = ({int prepared, int audited});

const int pineEmbeddedMaxRows = 4096;
const int pineEmbeddedMaxIndexTargets = 16;

List<int> pineEmbeddedIndexTargets(int length) {
  if (length < 1 || length > pineEmbeddedMaxRows) {
    throw RangeError.range(length, 1, pineEmbeddedMaxRows, 'length');
  }
  return List<int>.unmodifiable([
    for (var i = 256; i < length; i += 256) i,
    length,
  ]);
}

PineEmbeddedIndexReport validatePineEmbeddedIndexReport({
  required int length,
  required int expected,
  required Map<String, Object?> prepare,
  required Map<String, Object?> audit,
}) {
  final generation = prepare['generation'];
  bool matchesDetachedWorker(Map<String, Object?> message) =>
      message['ok'] == true &&
      message['generation'] is int &&
      message['generation'] == generation &&
      message['running'] == false &&
      message['cursor'] is int &&
      message['cursor'] == 0 &&
      message['length'] is int &&
      message['length'] == length;

  final prepared = prepare['indexed_targets'];
  final counters = audit['index_audit'];
  if (length < 1 ||
      length > pineEmbeddedMaxRows ||
      expected < 1 ||
      expected > pineEmbeddedMaxIndexTargets ||
      expected > length ||
      generation is! int ||
      generation < 1 ||
      !matchesDetachedWorker(prepare) ||
      !matchesDetachedWorker(audit) ||
      prepared is! int ||
      prepared != expected ||
      counters is! Map ||
      counters['rejected'] is! int ||
      counters['rejected'] != 0) {
    throw const FormatException('Local Replay index did not verify');
  }
  final checked = counters['checked'];
  if (checked is! int || checked < prepared || checked > length) {
    throw const FormatException(
      'Local Replay audit count is outside its route',
    );
  }
  return (prepared: prepared, audited: checked);
}
