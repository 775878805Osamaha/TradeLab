import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_editor_preview.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_process.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_preview.dart';

const _indicator = '''
//@version=6
indicator("Workspace test")
n = input.int(2, "Factor")
plot(close*n, "scaled")
''';
const _strategy = '''
//@version=6
strategy("Paper", process_orders_on_close=true)
if bar_index == 0
    strategy.entry("L", strategy.long, qty=1)
if bar_index == 1
    strategy.close("L")
plot(close)
''';

void main() {
  final env = Platform.environment;
  const keys = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES',
    'TRADELAB_PINE_TEST_PYTHON',
  ];
  testWidgets('isolated editor and chart, paper runs and real Replay prefix', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('pine-journey-');
    late PineWorkspaceStore store;
    final candles = <PineChartCandle>[
      for (var i = 0; i < 4; i++)
        PineChartCandle(
          TradeCandle(10.0 + i, 13.0 + i, 8.0 + i, 11.0 + i, sourceVolume: 1),
          i * 60000,
          (i + 1) * 60000,
        ),
    ];
    late PineRuntimeService service;
    await tester.runAsync(() async {
      store = PineWorkspaceStore(File('${directory.path}/workspace.json'));
      service = await PineRuntimeService.start(
        directJsonWire: true,
        bridgePath: env[keys[0]]!,
        pythonHome: env[keys[1]]!,
        modulesPath: env[keys[2]]!,
        workerCount: 2,
      );
      await store.save(
        PineWorkspaceSnapshot([
          PineWorkspaceScript(
            id: 'paper',
            title: 'Paper',
            kind: PineLaneKind.strategy,
            source: _strategy,
          ),
        ]),
      );
    });
    addTearDown(() async {
      await service.close();
      await directory.delete(recursive: true);
    });

    final tapeBuild = env['TRADELAB_PINE_REPLAY_TAPE_BUILD'];
    final indexDir = await tester.runAsync(
      () => Directory('${directory.path}/signed-replay').create(),
    );
    // Binary packs enforce owner-only directories. Only explicitly opted-in
    // Linux CI runs this extra path, using a directory we just created.
    if (tapeBuild != null) {
      final chmod = await tester.runAsync(
        () => Process.run('/bin/chmod', ['700', indexDir!.path]),
      );
      expect(chmod!.exitCode, 0);
    }

    final preparedSnapshot = File('${directory.path}/playback-input.json');
    await tester.runAsync(
      () => preparedSnapshot.writeAsString(
        jsonEncode({
          'series': {
            'symbol': 'TEST:PAIR',
            'timeframe': '1',
            'rows': [for (final bar in candles) bar.toPineBar().wire()],
          },
          'scripts': [
            {
              'key': 'paper',
              'source': _strategy,
              'inputs': <String, Object?>{},
              'statement_budget': 10000,
            },
            {
              'key': 'test',
              'source': _indicator,
              'inputs': {'Factor': 3},
              'statement_budget': 10000,
            },
          ],
          'stride': 8,
          'checkpoints': 0,
        }),
        flush: true,
      ),
    );

    Future<PineReplayProcess> openWorker({bool witness = false}) async {
      final worker = await PineReplayProcess.start(
        executable: env[keys[3]]!,
        arguments: [
          if (tapeBuild == null) ...[
            '-m',
            'runtime_probe.replay_worker',
          ] else ...[
            '-m',
            'replay_lab.run_native_worker',
            tapeBuild,
            indexDir!.path,
            '--span',
            '4',
            if (witness) '--witness',
          ],
        ],
        environment: {
          'PYTHONPATH': env[keys[2]]!,
          'PYTHONDONTWRITEBYTECODE': '1',
        },
      );
      try {
        final opened = await worker.openPrepared(preparedSnapshot);
        if (opened['ok'] != true) {
          throw StateError('Worker did not open: $opened');
        }
        return worker;
      } catch (_) {
        await worker.dispose();
        rethrow;
      }
    }

    if (tapeBuild != null) {
      await tester.runAsync(() async {
        final builder = await openWorker();
        try {
          expect((await builder.seek(1))['ok'], true);
          final stored = await builder.persistCheckpoint();
          expect(stored['ok'], true);
          expect(stored['checkpoint_bytes'], greaterThan(0));
        } finally {
          await builder.dispose();
        }
      });
    }

    // Child exit is an actual OS event. Start the subprocess, including its
    // stream and exit listeners, on the real clock before driving widget
    // gestures with the fake frame clock. The chart still owns and retires it.
    final playbackWorker = await tester.runAsync(
      () => openWorker(witness: tapeBuild != null),
    );
    expect(playbackWorker, isNotNull);
    var playbackOpens = 0;
    final binding = PineReplayPlaybackBinding(
      symbol: 'TEST:PAIR',
      timeframe: '1',
      length: candles.length,
      openWorker: () async {
        playbackOpens++;
        expect(playbackOpens, 1);
        return playbackWorker!;
      },
    );
    PineReplayPlaybackFrame? observed;
    Widget page({
      PineMode mode = PineMode.historical,
      String symbol = 'TEST:PAIR',
      String timeframe = '1',
      PineReplayPlaybackBinding? replay,
      int? cursor,
    }) => MaterialApp(
      home: Scaffold(
        body: PineWorkspacePreview(
          service: service,
          store: store,
          symbol: symbol,
          timeframe: timeframe,
          candles: candles,
          mode: mode,
          replayPlayback: replay,
          cursorExclusive: cursor,
          navigationWitness: true,
          drawingWitness: true,
          fullChartWitness: true,
          onReplayFrame: (value) => observed = value,
        ),
      ),
    );

    // Drive frames and real process/file activity without racing the fake clock.
    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (ready()) return;
      }
      fail('Timed out waiting for the actual workspace');
    }

    await tester.binding.setSurfaceSize(const Size(1024, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await tester.pumpWidget(page());
      await store.load();
    });
    await until(() => find.byType(TextField).evaluate().length == 4);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'test');
    await tester.enterText(fields.at(1), 'Indicator');
    await tester.enterText(fields.at(2), _indicator);
    await tester.enterText(fields.at(3), '{"Factor":3}');
    await tester.runAsync(() async {
      await tester.tap(find.text('حفظ'));
      await store.load();
    });
    await until(
      () => find
          .byKey(const ValueKey('pine-workspace-test'))
          .evaluate()
          .isNotEmpty,
    );
    final run = find.text('تشغيل المسارات المحفوظة');
    await tester.tap(run);
    await until(() => find.byType(PinePreviewOutput).evaluate().length == 2);
    expect(find.byType(PineWorkspaceChart), findsOneWidget);
    final overlays = tester
        .widgetList<PineChartOverlay>(find.byType(PineChartOverlay))
        .toList();
    expect(overlays.length, 2);
    expect(overlays.first.frame.fills.length, 2);
    expect(overlays.last.frame.plots.length, 4);
    expect(find.text('الإغلاقات: 1 · التعبئات: 2'), findsOneWidget);

    // Remount proves restore from disk rather than retained widget fields.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await tester.pumpWidget(page(mode: PineMode.replay));
      await store.load();
    });
    await until(
      () => find
          .byKey(const ValueKey('pine-workspace-test'))
          .evaluate()
          .isNotEmpty,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'تشغيل المسارات المحفوظة'),
          )
          .onPressed,
      isNull,
    );
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pine-workspace-test')));
    expect(
      tester.widget<TextField>(fields.at(3)).controller!.text,
      '{"Factor":3}',
    );

    await tester.pumpWidget(page(mode: PineMode.replay, replay: binding));
    await tester.tap(find.text('التالي'));
    await until(
      () =>
          observed?.cursor == 1 &&
          find.byType(PineChartOverlay).evaluate().length == 2,
    );
    expect(find.text('Replay السببي: 1 / 4'), findsOneWidget);
    if (tapeBuild != null) {
      final witness = await tester.runAsync(
        () =>
            File('${indexDir!.path}/plain-native-tape-witness.json')
                .readAsString(),
      );
      expect(witness, contains('"plain_native_tape_called": true'));
      expect(witness, contains('"memo_tokens": false'));
    }
    expect(find.byTooltip('Trend line'), findsOneWidget);
    expect(find.byTooltip('Delete selected drawing'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton && widget.tooltip == 'Trend line',
            ),
          )
          .onPressed,
      isNotNull,
    );
    for (final overlay in tester.widgetList<PineChartOverlay>(
      find.byType(PineChartOverlay),
    )) {
      expect(overlay.frame.plots.every((plot) => plot.barIndex == 0), isTrue);
      expect(overlay.frame.fills.every((fill) => fill.barIndex == 0), isTrue);
    }
    await tester.tap(find.text('السابق'));
    await until(() => observed?.cursor == 0);
    await tester.pump();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    // This context change retires the real worker. Await the same idempotent
    // drain while running the real clock: a fake timer or a scheduler race
    // must not substitute for proof that the subprocess stopped.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        page(
          mode: PineMode.replay,
          replay: binding,
          symbol: 'TEST:OTHER',
          timeframe: '5',
        ),
      );
      expect(playbackOpens, 1);
      await playbackWorker!.dispose();
    });
    expect(find.text('TEST:OTHER · 5'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.byType(PineChartOverlay), findsNothing);
    expect(find.byTooltip('Trend line'), findsNothing);
    expect(
      await tester.runAsync(() async => (await store.load()).scripts.length),
      2,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: keys.any((key) => !env.containsKey(key)));
}
