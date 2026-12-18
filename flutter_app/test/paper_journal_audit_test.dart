import 'package:flutter_test/flutter_test.dart';

import '../tool/check_paper_journal_audit.dart' as oracle;

void main() {
  test('persisted paper close outcomes are scoped and net of recorded fees',
      oracle.main);
}
