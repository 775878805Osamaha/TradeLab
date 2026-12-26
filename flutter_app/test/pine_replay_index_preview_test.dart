import 'dart:async';
import 'dart:io';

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

  testWidgets(
    'actual directory discovery and deep audit distinguish a corrupt record',
    (tester) async {
      final env = Platform.environment;
      final directory = Directory.systemTemp.createTempSync(
        'replay-index-inspect-',
      );
      addTearDown(() => directory.delete(recursive: true));
      var launches = 0;
      final plan = PineReplayIndexPlan(
        checkpoints: [8, 16],
        allowFastInspection: true,
        allowDeepAudit: true,
        openPrivateWorker: () => PineReplayProcess.start(
          executable: env['TRADELAB_PINE_TEST_PYTHON']!,
          arguments: [
            '-c',
            '''
import sys
from pathlib import Path
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from test_pine_replay_index_host import session
from runtime_probe.replay_worker import ReplayProtocol, _serve
with ReplayCheckpointSegmentStore(sys.argv[1], segment_span=16, binary_payload=True) as store:
    writer = session(store)
    writer.prepare_index([8, 16], authorized_through=16)
    pack, = Path(sys.argv[1]).glob("*.tlp")
    damaged = bytearray(pack.read_bytes())
    damaged[-1] ^= 1
    pack.write_bytes(damaged)
    replay = session(store)
    protocol = ReplayProtocol(checkpoint_store=store,
                              index_authorization=(replay._provenance_digest(None), 16))
    protocol.session = replay
    raise SystemExit(_serve(protocol))
''',
            '${directory.path}/private-${++launches}',
          ],
          environment: {
            'PYTHONPATH': env['TRADELAB_PINE_MODULES']!,
            'PYTHONDONTWRITEBYTECODE': '1',
          },
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PineReplayIndexPreview(plan: plan)),
        ),
      );
      await tester.runAsync(
        () => tester.tap(find.text('فحص فهرس Replay سريعًا')),
      );
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.textContaining('دون فحص الحالة').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(
        find.text('النقاط المدرجة في الدليل المصدّق: 2 (دون فحص الحالة)'),
        findsOneWidget,
      );
      expect(find.textContaining('نقاط الحالة المتحقق منها'), findsNothing);
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
        final button = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'تدقيق نقاط Replay دون تعديل'),
        );
        if (button.onPressed != null) break;
      }
      await tester.runAsync(
        () => tester.tap(find.text('تدقيق نقاط Replay دون تعديل')),
      );
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.textContaining('نتيجة التدقيق').evaluate().isNotEmpty) break;
      }
      expect(find.text('نتيجة التدقيق: 2 نقطة، المرفوضة: 1'), findsOneWidget);
      expect(find.textContaining('نقاط الحالة المتحقق منها'), findsNothing);
      expect(launches, 2);
    },
    skip:
        Platform.environment['TRADELAB_PINE_MODULES'] == null ||
        Platform.environment['TRADELAB_PINE_TEST_PYTHON'] == null,
  );

  testWidgets('retired fast inspection cannot populate replacement plan', (
    tester,
  ) async {
    final oldOpening = Completer<PineReplayProcess>();
    final initial = PineReplayIndexPlan(
      checkpoints: [8, 16],
      allowFastInspection: true,
      openPrivateWorker: () => oldOpening.future,
    );
    final replacement = PineReplayIndexPlan(
      checkpoints: [4, 8],
      openPrivateWorker: () => throw StateError('unused'),
    );
    Widget page(PineReplayIndexPlan plan) => MaterialApp(
      home: Scaffold(body: PineReplayIndexPreview(plan: plan)),
    );
    await tester.pumpWidget(page(initial));
    await tester.tap(find.text('فحص فهرس Replay سريعًا'));
    await tester.pump();
    expect(find.text('جارٍ فحص دليل الفهرس'), findsOneWidget);
    await tester.pumpWidget(page(replacement));
    oldOpening.completeError(StateError('replaced input generation'));
    await tester.pumpAndSettle();
    expect(find.textContaining('توقف عامل'), findsNothing);
    expect(find.textContaining('دون فحص الحالة'), findsNothing);
    expect(find.text('فحص فهرس Replay سريعًا'), findsNothing);
  });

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
