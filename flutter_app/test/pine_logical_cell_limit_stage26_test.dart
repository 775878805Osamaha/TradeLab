import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

void main() {
  final error = <String, Object?>{
    'phase': 'execution',
    'type': 'PineError',
    'message': 'persistent object graph exceeds 100000 cells',
    'update_index': 7,
  };

  Matcher diagnosis(Matcher detail) => isA<PineDiagnostic>()
      .having((diagnostic) => diagnostic.updateIndex, 'update', 7)
      .having(
        (diagnostic) => diagnostic.logicalCellLimit,
        'logical limit',
        detail,
      );

  final resource = <String, Object?>{
    'dimension': 'logical_cells',
    'limit': 100000,
    'visited_cells_at_rejection': 100096,
    'visited_references_at_rejection': 29000,
    'complete_census': false,
  };

  void rejected(int version, Map<String, Object?> payload, Matcher detail) {
    expect(
      () => PineResult.fromWire(
        <String, Object?>{'version': version, 'ok': false, 'error': payload},
        expectedMode: PineMode.replay,
        expectedVersion: version,
      ),
      throwsA(diagnosis(detail)),
    );
  }

  test('legacy rejection still works without typed detail', () {
    rejected(1, error, isNull);
  });

  test('v2 limit exposes a prefix, never a successful partial result', () {
    rejected(
      2,
      {...error, 'resource': resource},
      isA<PineLogicalCellLimit>()
          .having((detail) => detail.limit, 'limit', 100000)
          .having((detail) => detail.visitedCells, 'visited cells', 100096)
          .having(
            (detail) => detail.visitedReferences,
            'visited references',
            29000,
          ),
    );
  });

  test('unrecognized or contradictory optional details leave error intact', () {
    for (final override in <Map<String, Object?>>[
      {'dimension': 'worker_rss'},
      {'complete_census': true},
      {'limit': -1},
      {'visited_cells_at_rejection': 100000},
      {'visited_references_at_rejection': 1.5},
    ]) {
      rejected(2, {
        ...error,
        'resource': {...resource, ...override},
      }, isNull);
    }
  });
}
