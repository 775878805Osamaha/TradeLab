import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_index_preview.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_preview.dart';

void main() {
  final environment = Platform.environment;
  const keys = ['TRADELAB_PINE_BRIDGE', 'TRADELAB_PY_HOME', 'TRADELAB_PINE_MODULES'];

  testWidgets(
    'a saved script deletion retires index plan until host rebinds',
    (tester) async {
      final previousLaunch = Completer<PineReplayProcess>();
      late Directory directory;
      late PineWorkspaceStore store;
      late PineRuntimeService service;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('pine-index-fence-');
        store = PineWorkspaceStore(File('${directory.path}/workspace.json'));
        await store.save(PineWorkspaceSnapshot([
          PineWorkspaceScript(
            id: 'sample',
            title: 'Sample',
            kind: PineLaneKind.indicator,
            source: '//@version=6\nindicator("sample")\nplot(close)',
          ),
        ]));
        service = await PineRuntimeService.start(
          bridgePath: environment[keys[0]]!,
          pythonHome: environment[keys[1]]!,
          modulesPath: environment[keys[2]]!,
          workerCount: 1,
        );
      });
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });

      final first = PineReplayIndexPlan(
        openPrivateWorker: () => previousLaunch.future,
        checkpoints: [8, 16],
      );
      final next = PineReplayIndexPlan(
        openPrivateWorker: () async => throw StateError('not needed'),
        checkpoints: [8, 16],
      );
      Widget page(PineReplayIndexPlan plan) => MaterialApp(
        home: Scaffold(
          body: PineWorkspacePreview(
            service: service,
            store: store,
            symbol: 'TEST:PAIR',
            timeframe: '1',
            candles: const [],
            mode: PineMode.replay,
            replayIndexPlan: plan,
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(page(first));
        await store.load(); // Same store queue: await restoration.
      });
      await tester.pump();
      await tester.tap(find.text('إعداد فهرس Replay'));
      await tester.pump();
      expect(find.textContaining('0 / 2'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('إزالة السكربت'));
        await store.load(); // Wait for the actual file write to finish.
      });
      await tester.pump();
      expect(find.byType(PineReplayIndexPreview), findsNothing);
      previousLaunch.completeError(StateError('retired'));
      await tester.pumpAndSettle();
      expect(find.textContaining('توقف عامل'), findsNothing);
      await tester.pumpWidget(page(next));
      expect(find.text('إعداد فهرس Replay'), findsOneWidget);
    },
    skip: keys.any((key) => !environment.containsKey(key)),
  );
}
