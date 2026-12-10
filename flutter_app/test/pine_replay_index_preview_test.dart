import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_index_preview.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';

void main() {
  testWidgets('cancelled private launch cannot restart before it retires', (
    tester,
  ) async {
    final opening = Completer<PineReplayProcess>();
    final plan = PineReplayIndexPlan(
      openPrivateWorker: () => opening.future,
      checkpoints: [8, 16],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PineReplayIndexPreview(plan: plan)),
      ),
    );
    await tester.tap(find.text('إعداد فهرس Replay'));
    await tester.pump();
    expect(find.text('نقاط الحالة المحفوظة: 0 / 2'), findsOneWidget);
    await tester.tap(find.text('إلغاء الفهرسة'));
    await tester.pump();
    expect(find.text('أُلغيت الفهرسة'), findsOneWidget);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );
    opening.completeError(StateError('retired old launch'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNotNull,
    );
    expect(find.textContaining('توقف عامل'), findsNothing);
  });

  testWidgets(
    'removed generation cannot expose work after file or feed rebind',
    (tester) async {
      final oldOpening = Completer<PineReplayProcess>();
      final old = PineReplayIndexPlan(
        openPrivateWorker: () => oldOpening.future,
        checkpoints: [8, 16, 32],
      );
      final nextOpening = Completer<PineReplayProcess>();
      var newStarts = 0;
      final next = PineReplayIndexPlan(
        openPrivateWorker: () {
          newStarts++;
          return nextOpening.future;
        },
        checkpoints: [32, 64],
      );
      Widget page(PineReplayIndexPlan? plan) => MaterialApp(
        home: Scaffold(
          body: plan == null
              ? const SizedBox()
              : PineReplayIndexPreview(plan: plan),
        ),
      );
      await tester.pumpWidget(page(old));
      await tester.tap(find.text('إعداد فهرس Replay'));
      await tester.pump();
      expect(find.text('نقاط الحالة المحفوظة: 0 / 3'), findsOneWidget);
      await tester.pumpWidget(page(null));
      await tester.pumpWidget(page(next));
      oldOpening.completeError(StateError('retired context'));
      await tester.pumpAndSettle();
      expect(find.textContaining('توقف عامل'), findsNothing);
      expect(find.textContaining('0 / 3'), findsNothing);
      await tester.tap(find.text('إعداد فهرس Replay'));
      await tester.pump();
      expect(newStarts, 1);
      expect(find.text('نقاط الحالة المحفوظة: 0 / 2'), findsOneWidget);
      nextOpening.completeError(StateError('new worker did not start'));
      await tester.pumpAndSettle();
      expect(find.textContaining('توقف عامل'), findsOneWidget);
    },
  );

  test('index plan snapshots external input and rejects target ambiguity', () {
    final supplied = [8, 16];
    final plan = PineReplayIndexPlan(
      checkpoints: supplied,
      openPrivateWorker: () => throw StateError('not invoked'),
    );
    supplied[0] = 80;
    expect(plan.checkpoints, [8, 16]);
    expect(
      () => PineReplayIndexPlan(
        checkpoints: [8, 8],
        openPrivateWorker: () => throw StateError('not invoked'),
      ),
      throwsArgumentError,
    );
  });
}
