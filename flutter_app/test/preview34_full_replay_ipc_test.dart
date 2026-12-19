import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_full_replay_ipc.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_full_replay_pane.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_replay_diagnostic.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  test('diagnostic has a bounded chronological allowlist and no raw errors',
      () {
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android);
    trace.add(
      PreviewReplayDiagnosticOperation.launch,
      PreviewReplayDiagnosticOutcome.failed,
      stage: PreviewReplayStage.fromAndroid('/data/user/0/private/runtime'),
    );
    final fresh = jsonDecode(trace.toJson(workerPssKib: -1)) as Map;
    expect(fresh['worker_pss_kib'], isNull);
    expect(fresh['events'], [
      {'operation': 'launch', 'outcome': 'failed', 'stage': 'workerBootstrap'}
    ]);
    expect(trace.toJson(), isNot(contains('/data/')));
    for (var i = 0; i < PreviewReplayDiagnostic.maxEvents; i++) {
      trace.add(PreviewReplayDiagnosticOperation.seek,
          PreviewReplayDiagnosticOutcome.acknowledged);
    }
    trace.add(PreviewReplayDiagnosticOperation.cancel,
        PreviewReplayDiagnosticOutcome.started);
    final complete = jsonDecode(trace.toJson(workerPssKib: 32000)) as Map;
    expect(complete['truncated'], isTrue);
    expect(complete['worker_pss_kib'], 32000);
    final events = complete['events'] as List;
    expect(events, hasLength(PreviewReplayDiagnostic.maxEvents));
    expect(events.first, {'operation': 'seek', 'outcome': 'acknowledged'});
    expect(events.last, {'operation': 'cancel', 'outcome': 'started'});
    expect(
        PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.linux)
            .toJson(workerPssKib: 32000),
        contains('"worker_pss_kib":null'));
  });

  test(
    'operation time is bounded and terminal-only without clock timestamps',
    () {
      final trace = PreviewReplayDiagnostic(
        PreviewReplayDiagnosticHost.android,
      );
      const stages = [
        (PreviewReplayDiagnosticOutcome.started, 50),
        (PreviewReplayDiagnosticOutcome.failed, -1),
        (PreviewReplayDiagnosticOutcome.disconnected, 3),
        (PreviewReplayDiagnosticOutcome.acknowledged, 0),
        (PreviewReplayDiagnosticOutcome.cancelled, 120),
        (PreviewReplayDiagnosticOutcome.acknowledged, 600001),
        (PreviewReplayDiagnosticOutcome.resultSuppressed, 600000),
      ];
      for (final (outcome, elapsedMs) in stages) {
        trace.add(
          PreviewReplayDiagnosticOperation.seek,
          outcome,
          elapsedMs: elapsedMs,
        );
      }
      final events = (jsonDecode(trace.toJson()) as Map)['events'] as List;
      expect(events.map((event) => event['elapsed_ms']), [
        null,
        null,
        null,
        0,
        120,
        null,
        600000,
      ]);
      expect(trace.toJson(), isNot(contains('timestamp')));
    },
  );

  test('Android Replay distinguishes directory checks without exporting paths',
      () {
    const stages = {
      'worker_directory': PreviewReplayStage.workerDirectory,
      'worker_directory_path': PreviewReplayStage.workerDirectoryPath,
      'worker_directory_create': PreviewReplayStage.workerDirectoryCreate,
      'worker_directory_owner': PreviewReplayStage.workerDirectoryOwner,
      'worker_directory_permissions':
          PreviewReplayStage.workerDirectoryPermissions,
    };
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android);
    for (final entry in stages.entries) {
      final stage = PreviewReplayStage.fromAndroid(entry.key);
      expect(stage, entry.value);
      trace.add(PreviewReplayDiagnosticOperation.launch,
          PreviewReplayDiagnosticOutcome.failed,
          stage: stage);
    }
    final receipt = jsonDecode(trace.toJson()) as Map;
    expect((receipt['events'] as List).map((row) => row['stage']),
        stages.values.map((stage) => stage.name));
    expect(PreviewReplayStage.fromAndroid('worker_directory_path: /private'),
        PreviewReplayStage.workerBootstrap);
  });

  test('only published seek or resume can report authenticated disk restore',
      () {
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android);
    for (final (operation, result) in [
      (
        PreviewReplayDiagnosticOperation.seek,
        PreviewReplayDiagnosticOutcome.acknowledged
      ),
      (
        PreviewReplayDiagnosticOperation.resume,
        PreviewReplayDiagnosticOutcome.acknowledged
      ),
      (
        PreviewReplayDiagnosticOperation.seek,
        PreviewReplayDiagnosticOutcome.resultSuppressed
      ),
      (
        PreviewReplayDiagnosticOperation.prepare,
        PreviewReplayDiagnosticOutcome.acknowledged
      ),
    ]) {
      trace.add(operation, result, restoredFromDisk: true);
    }
    final events = (jsonDecode(trace.toJson()) as Map)['events'] as List;
    expect(events.map((event) => event['authenticated_disk_restore']),
        [true, true, null, null]);
  });

  test('published restore and verified cancellation survive ring eviction', () {
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android);
    trace.add(
      PreviewReplayDiagnosticOperation.seek,
      PreviewReplayDiagnosticOutcome.resultSuppressed,
      restoredFromDisk: true,
    );
    trace.add(
      PreviewReplayDiagnosticOperation.cancel,
      PreviewReplayDiagnosticOutcome.started,
    );
    expect((jsonDecode(trace.toJson()) as Map)['observed'], isNull);
    trace.notePublishedDiskRestore();
    trace.noteWorkerCloseAcknowledged();
    trace.add(
      PreviewReplayDiagnosticOperation.cancel,
      PreviewReplayDiagnosticOutcome.acknowledged,
    );
    trace.add(
      PreviewReplayDiagnosticOperation.audit,
      PreviewReplayDiagnosticOutcome.cancelled,
      stage: PreviewReplayStage.cancelled,
    );
    for (var i = 0; i < PreviewReplayDiagnostic.maxEvents; i++) {
      trace.add(
        PreviewReplayDiagnosticOperation.bookmarkSave,
        PreviewReplayDiagnosticOutcome.acknowledged,
      );
    }
    final report = jsonDecode(trace.toJson()) as Map;
    expect(report['truncated'], isTrue);
    expect(report['worker_pss_kib'], isNull);
    expect(report['observed'], {
      'authenticated_disk_restore': true,
      'cancel_acknowledged': true,
      'operation_cancelled': true,
      'worker_close_acknowledged': true,
    });
    expect(report['events'], hasLength(PreviewReplayDiagnostic.maxEvents));
    expect(
      (jsonDecode(
        PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android).toJson(),
      ) as Map)['observed'],
      isNull,
    );
  });

  test('confirmed release retains only the old worker manual PSS sample', () {
    const historical = 'last_manual_pss_before_confirmed_release_kib';
    final trace = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.android);
    Map report({int? current}) =>
        jsonDecode(trace.toJson(workerPssKib: current)) as Map;
    expect(report(current: 100)['worker_pss_kib'], 100);
    expect(report(current: 100)[historical], isNull);
    trace.noteExplicitWorkerRelease(lastManualPssKib: 100);
    expect(report()['worker_pss_kib'], isNull);
    expect(report()[historical], 100);
    expect(report(current: 200)['worker_pss_kib'], 200);
    expect(report(current: 200)[historical], 100);
    trace.noteExplicitWorkerRelease(lastManualPssKib: -1);
    expect(report()[historical], isNull);
    final linux = PreviewReplayDiagnostic(PreviewReplayDiagnosticHost.linux)
      ..noteExplicitWorkerRelease(lastManualPssKib: 100);
    expect((jsonDecode(linux.toJson(workerPssKib: 200)) as Map)[historical],
        isNull);
  });

  test('Replay failure exposes only an allowlisted public stage', () {
    expect(PreviewReplayStage.fromAndroid('python_import'),
        PreviewReplayStage.pythonImport);
    expect(PreviewReplayStage.fromAndroid('worker_workspace'),
        PreviewReplayStage.workerWorkspace);
    expect(PreviewReplayStage.fromAndroid('/private/runtime.txt'),
        PreviewReplayStage.workerBootstrap);
    expect(PreviewReplayStage.fromAndroid({'stage': 'native_library'}),
        PreviewReplayStage.workerBootstrap);
    expect(
        PreviewReplayFailure(PreviewReplayStage.fromAndroid('owner-token'))
            .toString(),
        'PreviewReplayFailure(workerBootstrap)');
  });

  test('preflight distinguishes fixed install gates without echoing inputs',
      () {
    expect(PreviewReplayStage.androidPreflightFailure('ready'), isNull);
    for (final (wire, expected) in [
      ('channel_closed', PreviewReplayStage.channelClosed),
      ('app_identity', PreviewReplayStage.appIdentity),
      ('android_api', PreviewReplayStage.androidApi),
      ('android_abi', PreviewReplayStage.androidAbi),
      ('packaged_jni', PreviewReplayStage.packagedJni),
      ('service_manifest', PreviewReplayStage.serviceManifest),
    ]) {
      expect(PreviewReplayStage.androidPreflightFailure(wire), expected);
      expect(PreviewReplayStage.fromAndroid(wire), expected);
    }
    expect(PreviewReplayStage.androidPreflightFailure({'ready': true}),
        PreviewReplayStage.availability);
    expect(PreviewReplayStage.androidPreflightFailure('/private/device/lib'),
        PreviewReplayStage.availability);
    expect(PreviewReplayStage.fromAndroid('ready'),
        PreviewReplayStage.workerBootstrap);
  });

  test('only an operation cancellation has the fixed cancelled stage', () {
    expect(
        PreviewReplayStage.rejectedRequest(
            PreviewReplayStage.indexPrepare, 'cancelled'),
        PreviewReplayStage.cancelled);
    expect(
        PreviewReplayStage.rejectedRequest(
            PreviewReplayStage.sessionOpen, 'cancelled'),
        PreviewReplayStage.sessionOpen);
    expect(
        PreviewReplayStage.rejectedRequest(
            PreviewReplayStage.seek, 'untrusted diagnostic'),
        PreviewReplayStage.seek);
  });

  test(
    'bounded projection refuses a mislabeled cursor, NaN and future bars',
    () {
      Map<String, dynamic> at(
        int cursor,
        int first, {
        num price = 100,
        Object? tier = 'active',
      }) =>
          {
            'cursor': cursor,
            'rows': [
              [first, price, 101, 99, 100, 1],
            ],
            'synthetic_plot': 500.0,
            'rejected_anchors': 0,
            'restore_tier': tier,
          };
      expect(
        PreviewFullReplayFrame.decode(at(1, 0), 1).candles.single.closeUtcMs,
        60000,
      );
      expect(
        PreviewFullReplayFrame.decode(at(1, 0), 1).restoredFromDisk,
        isFalse,
      );
      expect(
        PreviewFullReplayFrame.decode(
          at(1, 0, tier: 'disk'),
          1,
        ).restoredFromDisk,
        isTrue,
      );
      expect(
        () => PreviewFullReplayFrame.decode(at(1, 0, tier: 'unknown'), 1),
        throwsFormatException,
      );
      expect(
        () => PreviewFullReplayFrame.decode(at(1, 0, tier: null), 1),
        throwsFormatException,
      );
      expect(
        () => PreviewFullReplayFrame.decode({
          'cursor': 0,
          'rows': [],
          'synthetic_plot': null,
          'rejected_anchors': 0,
          'restore_tier': 'disk',
        }, 0),
        throwsFormatException,
      );
      expect(
        () => PreviewFullReplayFrame.decode(at(1, 60000), 1),
        throwsFormatException,
      );
      expect(
        () => PreviewFullReplayFrame.decode(at(1, 0), 0),
        throwsFormatException,
      );
      expect(
        () => PreviewFullReplayFrame.decode(at(1, 0, price: double.nan), 1),
        throwsFormatException,
      );
    },
  );

  test('host index audit exposes its own request id and completes verification',
      () async {
    if (!PreviewFullReplayClient.enabled) return;
    final client = await PreviewFullReplayClient.launch();
    try {
      await client.open();
      final prepare = client.prepare((_) {});
      expect(await prepare.$2, 638);
      final audit = client.audit();
      expect(audit.$1, greaterThan(prepare.$1));
      await audit.$2;
      await client.verify();
    } finally {
      await client.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('active worker can be retired while preparing the index',
      (tester) async {
    if (!PreviewFullReplayClient.enabled) return;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 650; i++) {
        if (done()) return;
        await tester.runAsync(() => Future<void>.delayed(
              const Duration(milliseconds: 20),
            ));
        await tester.pump(const Duration(milliseconds: 25));
      }
      fail('Worker lifecycle did not settle');
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PreviewFullReplayPane(onExit: () {})),
    ));
    const tools = Key('preview34-full-context-worker-tools');
    await until(() => find.byKey(tools).evaluate().isNotEmpty);
    await tester.tap(find.byKey(tools));
    await tester.pump();
    final prepare = find.byKey(const Key('preview34-full-context-prepare'));
    tester.widget<PreviewAction>(prepare).onPressed!();
    await tester.pump();
    final stop = find.byKey(const Key('preview34-full-context-stop-active'));
    expect(stop, findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(find.byType(PineWorkspaceChart), findsNothing);
    final connect = find.byKey(const Key('preview34-full-context-connect'));
    await until(() => connect.evaluate().isNotEmpty);
    expect(find.byKey(const Key('preview34-full-context-stop-active')),
        findsNothing);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? clipboard;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final copy =
        find.byKey(const Key('preview34-full-context-copy-diagnostic'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await until(() => clipboard != null);
    final report = jsonDecode(clipboard!) as Map;
    final events = report['events'] as List;
    expect(report['observed'], containsPair('worker_close_acknowledged', true));
    expect(
        events.any((row) =>
            row['operation'] == 'release' && row['outcome'] == 'acknowledged'),
        isTrue);
    expect(find.byType(PineWorkspaceChart), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'isolated chart enters real stdio Replay and reveals a bounded prefix',
    (tester) async {
      if (!PreviewFullReplayClient.enabled) return;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      final symbols = ValueNotifier<TradeSymbol?>(null);
      addTearDown(symbols.dispose);
      final evidence = Platform.environment['TRADELAB_STAGE46_REPLAY_RENDER'];
      final baseline =
          Platform.environment['TRADELAB_STAGE46_REPLAY_BASELINE'] == '1';
      final locale =
          Platform.environment['TRADELAB_REPLAY_EVIDENCE_LOCALE'] ?? 'en';
      final ar = locale == 'ar';
      final textFont = Platform.environment['TRADELAB_REPLAY_EVIDENCE_FONT'];
      final iconFont = Platform.environment['TRADELAB_REPLAY_ICON_FONT'];
      final axisFont = Platform.environment['TRADELAB_REPLAY_AXIS_FONT'];
      if (textFont != null || iconFont != null || axisFont != null) {
        await tester.runAsync(() async {
          for (final (name, path) in [
            ('ReplayEvidence', textFont),
            ('MaterialIcons', iconFont),
            ('sans-serif', axisFont),
          ]) {
            if (path == null) continue;
            final bytes = File(path).readAsBytesSync();
            await (FontLoader(name)
                  ..addFont(
                    Future.value(ByteData.sublistView(bytes)),
                  ))
                .load();
          }
        });
      }
      if (evidence != null) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
      }
      const renderKey = Key('stage46-replay-evidence');
      await tester.pumpWidget(
        RepaintBoundary(
          key: renderKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: textFont == null
                ? null
                : preview34Theme(
                    ar ? Brightness.dark : Brightness.light,
                    fontFamily: 'ReplayEvidence',
                  ),
            home: Scaffold(
              body: Preview34ChartScreen(
                active: true,
                symbols: symbols,
                onAccount: () {},
                onImmersive: (_) {},
                loadMarket: (_, __) async =>
                    throw StateError('network disabled for test'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preview34-chart-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preview34-full-context-option')));
      // The connecting spinner cannot settle before real process output.
      // Pump only the route transition; drain asynchronously below.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 1500; i++) {
          if (done()) return;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        fail('Expected Dart/Flutter subprocess state not reached');
      }

      const seek = Key('preview34-full-context-seek');
      await until(() => find.byKey(seek).evaluate().isNotEmpty);
      // The host subprocess is not an Android process sample source.
      expect(
        find.byKey(const Key('preview34-full-context-worker-pss')),
        findsNothing,
      );
      final slider = find.byKey(const Key('preview34-full-context-position'));
      await until(() => tester.widget<Slider>(slider).onChanged != null);
      tester.widget<Slider>(slider).onChanged!(129);
      await tester.pump();
      await tester.tap(find.byKey(seek));
      await tester.pump();
      await until(() => find.byType(PineWorkspaceChart).evaluate().isNotEmpty);
      final chart = tester.widget<PineWorkspaceChart>(
        find.byType(PineWorkspaceChart),
      );
      expect(chart.historicalCandles.length, 128);
      expect(chart.historicalCandles.last.closeUtcMs, 129 * 60000);
      Future<void> capture(String name) async {
        if (evidence == null) return;
        await until(() => tester.widget<Slider>(slider).onChanged != null);
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(renderKey),
        );
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            Directory(evidence).createSync(recursive: true);
            File('$evidence/$name.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        });
      }

      await capture('replay-${baseline ? 'before' : 'after'}');
      if (!baseline) {
        final tools = find.byKey(
          const Key('preview34-full-context-worker-tools'),
        );
        expect(tools, findsOneWidget);
        expect(
          find.byKey(const Key('preview34-full-context-prepare')),
          findsNothing,
        );
        final next = find.byKey(const Key('preview34-full-context-next'));
        await until(() => tester.widget<PreviewAction>(next).onPressed != null);
        await tester.tap(next);
        await tester.pump();
        int? lastClose() {
          final chart = find.byType(PineWorkspaceChart);
          return chart.evaluate().isEmpty
              ? null
              : tester
                  .widget<PineWorkspaceChart>(chart)
                  .historicalCandles
                  .last
                  .closeUtcMs;
        }

        // An old authenticated prefix is allowed only while moving forward.
        expect(lastClose(), anyOf(129 * 60000, 130 * 60000));
        await until(() => lastClose() == 130 * 60000);
        await until(() => tester.widget<Slider>(slider).onChanged != null);
        await tester.tap(find.byKey(const Key('preview34-full-context-prev')));
        await tester.pump();
        expect(lastClose(), anyOf(isNull, 129 * 60000));
        await until(() => lastClose() == 129 * 60000);
        await until(() => tester.widget<Slider>(slider).onChanged != null);

        final play = find.byKey(const Key('preview34-full-context-play'));
        final speed = find.byKey(const Key('preview34-full-context-speed'));
        await tester.tap(speed);
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const Key('preview-replay-speed-choice-4')));
        await tester.pumpAndSettle();
        expect(tester.widget<PreviewAction>(speed).visibleLabel, '4×');
        await tester.tap(play);
        await tester.pump(const Duration(milliseconds: 250));
        for (var i = 0; i < 400 && lastClose() != 130 * 60000; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(lastClose(), 130 * 60000);
        await tester.tap(play);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.widget<PreviewAction>(play).selected, isFalse);
        expect(lastClose(), 130 * 60000);

        // Launch a real stdio autoplay request, background before its
        // asynchronous response is drained, and retain the verified cursor.
        await tester.tap(play);
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.widget<Slider>(slider).onChanged, isNull);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await until(() => tester.widget<Slider>(slider).onChanged != null);
        expect(lastClose(), 130 * 60000);
        expect(tester.widget<Slider>(slider).value, 130);
        expect(tester.widget<PreviewAction>(play).onPressed, isNull);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(seconds: 2));
        expect(lastClose(), 130 * 60000);
        expect(tester.widget<PreviewAction>(play).label,
            ar ? 'استئناف Replay' : 'Resume Replay');
        final cue =
            find.byKey(const Key('preview34-full-context-background-pause'));
        expect(
            tester.widget<Text>(cue).data,
            ar
                ? 'اضغط تشغيل للمتابعة من آخر شمعة مؤكدة.'
                : 'Press Play to continue from the last verified bar.');
        if (textFont != null && iconFont != null && axisFont != null) {
          await capture('replay-background-resume-$locale');
        }
        await tester.tap(play);
        await tester.pump(const Duration(milliseconds: 250));
        await until(() => lastClose() == 131 * 60000);
        await tester.tap(play);
        await tester.pump();
        expect(lastClose(), 131 * 60000);

        // The explicit Pause control retires an active autoplay seek too.
        await tester.tap(play);
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.widget<Slider>(slider).onChanged, isNull);
        await tester.tap(play);
        await until(() => tester.widget<Slider>(slider).onChanged != null);
        await tester.pump(const Duration(seconds: 1));
        expect(lastClose(), 131 * 60000);
        expect(tester.widget<Slider>(slider).value, 131);

        await tester.tap(tools);
        await tester.pump();
        expect(
          find.byKey(const Key('preview34-full-context-prepare')),
          findsOneWidget,
        );
      }
      // A frame paints while its bookmark fsync is still completing. The slider
      // is not enabled until the acknowledgement, even though candles exist.
      await until(() => tester.widget<Slider>(slider).onChanged != null);
      tester.widget<Slider>(slider).onChanged!(1);
      await tester.pump();
      expect(find.byType(PineWorkspaceChart), findsNothing);
      await tester.tap(find.byKey(seek));
      await tester.pump();
      await until(() => find.byType(PineWorkspaceChart).evaluate().isNotEmpty);
      expect(
        tester
            .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
            .historicalCandles
            .single
            .closeUtcMs,
        60000,
      );
      if (const String.fromEnvironment('TRADELAB_SYNTH_REPLAY_STATE')
          .isNotEmpty) {
        final restart = find.byKey(const Key('preview34-full-context-restart'));
        await until(
          () =>
              restart.evaluate().isNotEmpty &&
              tester.widget<PreviewAction>(restart).onPressed != null,
        );
        await tester.ensureVisible(restart);
        await tester.tap(restart);
        await tester.pump();
        expect(find.byType(PineWorkspaceChart), findsNothing);
        final resume = find.byKey(const Key('preview34-full-context-resume'));
        await until(
          () =>
              resume.evaluate().isNotEmpty &&
              tester.widget<PreviewAction>(resume).onPressed != null,
        );
        expect(find.byType(PineWorkspaceChart), findsNothing);
        expect(tester.widget<PreviewAction>(resume).label,
            ar ? 'استئناف من 1' : 'Resume at 1');
        await tester.tap(resume);
        await tester.pump();
        await until(
          () => find.byType(PineWorkspaceChart).evaluate().isNotEmpty,
        );
        expect(
          tester
              .widget<PineWorkspaceChart>(find.byType(PineWorkspaceChart))
              .historicalCandles
              .single
              .closeUtcMs,
          60000,
        );
        await until(
          () => tester.widget<PreviewAction>(restart).onPressed != null,
        );
      }
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? clipboard;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      expect(clipboard, isNull);
      final release = find.byKey(const Key('preview34-full-context-release'));
      await until(
        () => tester.widget<PreviewAction>(release).onPressed != null,
      );
      await tester.ensureVisible(release);
      await tester.tap(release);
      await tester.pump();
      expect(find.byType(PineWorkspaceChart), findsNothing);
      await until(
        () => find
            .byKey(const Key('preview34-full-context-connect'))
            .evaluate()
            .isNotEmpty,
      );
      final copy = find.byKey(
        const Key('preview34-full-context-copy-diagnostic'),
      );
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await until(() => clipboard != null);
      final exported = jsonDecode(clipboard!) as Map;
      expect(exported['host'], 'linux');
      expect(exported['worker_pss_kib'], isNull);
      final events = exported['events'] as List;
      expect(
        exported['observed'],
        containsPair('worker_close_acknowledged', true),
      );
      expect(
        events,
        contains(
          isA<Map>()
              .having((e) => e['operation'], 'operation', 'release')
              .having((e) => e['outcome'], 'outcome', 'acknowledged'),
        ),
      );
      expect(
        events.any(
          (entry) =>
              entry is Map &&
              entry['operation'] == 'seek' &&
              entry['outcome'] == 'acknowledged' &&
              entry['elapsed_ms'] is int &&
              (entry['elapsed_ms'] as int) >= 0 &&
              (entry['elapsed_ms'] as int) <=
                  PreviewReplayDiagnostic.maxElapsedMs,
        ),
        isTrue,
        reason: 'A successful timed seek must be present in the exported JSON',
      );
      expect(clipboard, isNot(contains('cursor')));
      expect(clipboard, isNot(contains('rows')));
      expect(clipboard, isNot(contains(PreviewFullReplayClient.root)));
      await tester.tap(find.byKey(const Key('preview34-full-context-exit')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      // Settle the bounded worker-reap grace period on the widget fake clock.
      // Giving process I/O wall time alone does not advance this timer.
      await tester.pump(const Duration(seconds: 3));
      expect(
        find.byKey(const Key('preview34-full-context-pane')),
        findsNothing,
      );
      expect(find.byType(PineWorkspaceChart), findsNothing);
    },
  );
}
