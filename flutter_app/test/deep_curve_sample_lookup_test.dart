import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/deep_curve_sample_lookup.dart';

void main() {
  final a = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
  final b = DateTime.utc(2026, 1, 8).millisecondsSinceEpoch;
  final c = DateTime.utc(2026, 1, 8, 0, 0, 0, 1).millisecondsSinceEpoch;
  test('only exact UTC observed points accept direct submit', () {
    expect(deepCurveSampleLookup([a, b], '2026-01-08').indices, [1]);
    expect(deepCurveSampleLookup([a, b], '2026-01-08').exact, isNull);
    expect(deepCurveSampleLookup([a, b], '٢٠٢٦-٠١-٠٨ ٠٠:٠٠:٠٠ UTC').exact, 1);
    expect(deepCurveSampleLookup([a, b], '2026-01-08T00:00:00.000Z').exact, 1);
    expect(deepCurveSampleLookup([a, c], '2026-01-08T00:00:00Z').exact, isNull);
    expect(deepCurveSampleLookup([b, b], '2026-01-08T00:00:00Z').exact, isNull);
    expect(deepCurveSampleLookup([a, b], '2025-12-32T00:00:00Z').count, 0);
    expect(deepCurveSampleLookup([a, b], '2026-01-07T23:59:59Z').count, 0);
  });
  test('bounded browsable rows do not truncate lookup coverage', () {
    final sampled = [for (var i = 0; i < 84; i++) a + i * 60000];
    final result = deepCurveSampleLookup(sampled, '');
    expect(result.count, 84);
    expect(result.indices.length, 16);
    expect(deepCurveSampleLookup(sampled, '2026-01-01T01:23:00Z').exact, 83);
  });
}
