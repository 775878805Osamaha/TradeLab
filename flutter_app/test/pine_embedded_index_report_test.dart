import 'package:flutter_test/flutter_test.dart';
import '../lib/pine_runtime/pine_embedded_index_report.dart';

void main() {
  test('local plan is ordered and bounded and includes the last candle', () {
    expect(pineEmbeddedIndexTargets(1), [1]);
    expect(pineEmbeddedIndexTargets(256), [256]);
    expect(pineEmbeddedIndexTargets(257), [256, 257]);
    final full = pineEmbeddedIndexTargets(4096);
    expect(full, List.generate(16, (i) => 256 * (i + 1)));
    expect(() => full.add(4097), throwsUnsupportedError);
    expect(() => pineEmbeddedIndexTargets(0), throwsRangeError);
    expect(() => pineEmbeddedIndexTargets(4097), throwsRangeError);
    expect(() => pineEmbeddedIndexTargets(11481), throwsRangeError);
  });

  test('reports requested targets separately from all audited local anchors',
      () {
    final common = <String, Object?>{
      'ok': true,
      'cursor': 0,
      'length': 4096,
      'generation': 1,
      'running': false,
    };
    final prepare = {...common, 'indexed_targets': 16};
    final audit = {
      ...common,
      'index_audit': {'checked': 19, 'rejected': 0}
    };
    final result = validatePineEmbeddedIndexReport(
      length: 4096,
      expected: 16,
      prepare: prepare,
      audit: audit,
    );
    expect(result, (prepared: 16, audited: 19));

    for (final invalid in [
      {...prepare, 'indexed_targets': 15},
      {...prepare, 'cursor': 16},
      {...prepare, 'length': 11481},
    ]) {
      expect(
        () => validatePineEmbeddedIndexReport(
          length: 4096,
          expected: 16,
          prepare: invalid,
          audit: audit,
        ),
        throwsFormatException,
      );
    }
    for (final invalid in [
      {
        ...audit,
        'index_audit': {'checked': 15, 'rejected': 0}
      },
      {
        ...audit,
        'index_audit': {'checked': 19, 'rejected': 1}
      },
      {
        ...audit,
        'index_audit': {'checked': 4097, 'rejected': 0}
      },
      {...audit, 'cursor': 1},
      {...audit, 'generation': 2},
      {...audit, 'generation': 1.0},
      {...audit, 'running': true},
      {...audit, 'length': 11481},
    ]) {
      expect(
        () => validatePineEmbeddedIndexReport(
          length: 4096,
          expected: 16,
          prepare: prepare,
          audit: invalid,
        ),
        throwsFormatException,
      );
    }
  });
}
