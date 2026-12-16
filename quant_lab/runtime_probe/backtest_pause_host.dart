// Standalone Dart/FFI host witness. No Flutter or device access.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/src/native_backtest_control.dart';
import '../../flutter_app/lib/pine_runtime/pine_embedded_replay.dart';
import '../../flutter_app/lib/pine_runtime/deep_backtest_window_bounds.dart';
import '../../flutter_app/lib/pine_runtime/preview_host_backtest_control.dart';
import '../../flutter_app/lib/pine_runtime/src/native_ffi.dart';

void require(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> waitFor(bool Function() predicate) async {
  final timer = Stopwatch()..start();
  while (!predicate()) {
    require(timer.elapsedMilliseconds < 5000, 'Host state did not advance');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> main(List<String> args) async {
  final [bridge, ordinary, home, modules, directory] = args;
  final unsupported = NativeControlledBacktest(ordinary, replayAddress: 0);
  require(
    !unsupported.supported && !unsupported.requestPause(true),
    'ABI1 advertised unsupported control',
  );
  final native = Native(bridge);
  native.initialize(home, modules);
  final replay = native.replayCreate();
  final releaseBoundary = File('$directory/boundary');
  final expireDeadline = File('$directory/expire');
  final archive = {
    'provider': 'binance',
    'venue': 'spot',
    'symbol': 'BTCUSDT',
    'timeframe_ms': 60000,
    'start_ms': 0,
    'end_ms': 620 * 60000,
  };
  List<int> request(String marker) => utf8.encode(
    jsonEncode({
      'version': 1,
      'generation': 0,
      'command': 'deep_backtest_run',
      'scope': archive,
      'source':
          '''
//@version=6
strategy("Host fixture", process_orders_on_close=true)
if bar_index == 254
    strategy.entry("L", strategy.long)
if bar_index == 299
    strategy.close("L")
plot(close)
// $marker
''',
      'inputs': {},
    }),
  );

  NativeControlledBacktest fresh() =>
      NativeControlledBacktest(bridge, replayAddress: replay.address);
  try {
    final unused = fresh();
    await unused.close();
    require(
      unused.terminal == NativeBacktestTerminal.closedWithoutRun,
      'unused close state',
    );
    var rejected = false;
    try {
      await unused.run(request('never'));
    } on StateError {
      rejected = true;
    }
    require(rejected, 'closed owner reopened');
    final baseline = fresh();
    releaseBoundary.writeAsStringSync('go');
    final expected = await baseline.run(request('same source'));
    require(
      expected.status == tlOk && (expected.output as Map)['ok'] == true,
      'baseline failed',
    );
    releaseBoundary.deleteSync();
    await baseline.close();
    require(
      baseline.terminal == NativeBacktestTerminal.completed,
      'close hid completion',
    );

    for (final action in ['resume', 'cancel', 'close', 'expire']) {
      final job = fresh();
      require(
        job.supported && !job.requestPause(true),
        'control before ownership',
      );
      final pending = job.run(request('same source'));
      try {
        await waitFor(() => job.pauseState == NativeBacktestPauseState.running);
        require(job.requestPause(true), 'pause request rejected');
        require(
          job.pauseState == NativeBacktestPauseState.pauseRequested,
          'request misreported as acknowledged',
        );
        require(
          !baseline.requestPause(false),
          'retired controller can mutate new job',
        );
        releaseBoundary.writeAsStringSync('go');
        await waitFor(() => job.pauseState == NativeBacktestPauseState.paused);
        if (action == 'cancel' || action == 'close') {
          if (action == 'cancel') {
            require(
              job.cancel() && !job.cancel() && !job.requestPause(false),
              'cancel not irreversible',
            );
          }
          final retiring = job.close();
          require(
            identical(retiring, job.close()),
            'close did not share retirement',
          );
          await retiring;
          final result = await pending;
          require(
            result.status == tlCancelled &&
                result.output == null &&
                job.terminal == NativeBacktestTerminal.cancelled,
            'canceled backtest exposed a buffer or wrong terminal',
          );
        } else if (action == 'expire') {
          expireDeadline.writeAsStringSync('go');
          final result = await pending;
          final output = result.output as Map;
          require(
            result.status == tlOk &&
                output['ok'] == false &&
                !output.containsKey('receipt') &&
                job.terminal == NativeBacktestTerminal.deadline,
            'paused deadline published a receipt or wrong terminal',
          );
          await job.close();
          require(
            job.terminal == NativeBacktestTerminal.deadline,
            'close hid deadline',
          );
        } else {
          require(job.requestPause(false), 'resume rejected');
          final result = await pending;
          require(
            result.status == tlOk &&
                jsonEncode(result.output) == jsonEncode(expected.output) &&
                job.terminal == NativeBacktestTerminal.completed,
            'resumed result changed',
          );
        }
        require(
          job.pauseState == NativeBacktestPauseState.unavailable &&
              !job.requestPause(true) &&
              !job.cancel(),
          'retired job accepted control',
        );
      } finally {
        if (!releaseBoundary.existsSync())
          releaseBoundary.writeAsStringSync('go');
        await job.close();
        await pending;
        releaseBoundary.deleteSync();
        if (expireDeadline.existsSync()) expireDeadline.deleteSync();
      }
    }
  } finally {
    native.replayRelease(replay);
  }
  Future<PineEmbeddedReplay> launch() => PineEmbeddedReplay.start(
    bridgePath: bridge,
    pythonHome: home,
    modulesPath: modules,
  );
  final parsed = jsonDecode(utf8.decode(request('embedded source'))) as Map;
  final script = parsed['source'] as String;
  final session = await launch();
  Future<Map<String, Object?>> normal() =>
      session.deepBacktestRun(archive, source: script, inputs: const {});
  try {
    releaseBoundary.writeAsStringSync('go');
    final baseline = await normal();
    require(baseline['ok'] == true, 'ordinary Preview launch failed');
    DateTime candle(int minute) =>
        DateTime.fromMillisecondsSinceEpoch(minute * 60000, isUtc: true);
    final bounds = deepBacktestWindowBounds(
      start: candle(600),
      end: candle(640),
      firstMounted: candle(0),
      endMounted: candle(620),
      interval: const Duration(minutes: 1),
    );
    require(
      bounds == (requested: 40, insideMount: 20, outsideMount: 20),
      'local grid count claimed more than the mounted bounds',
    );
    final series = Map<String, Object?>.of(archive)
      ..remove('start_ms')
      ..remove('end_ms');
    final outOfBounds = await session.deepBacktestPreflight(series, {
      'horizon': 'custom',
      'start_ms': 600 * 60000,
      'end_ms': 640 * 60000,
    });
    require(
      outOfBounds['ok'] == false && !outOfBounds.containsKey('receipt'),
      'local diagnostic added nonexistent worker authority',
    );
    final exact = await session.deepBacktestPreflight(series, {
      'horizon': 'custom',
      'start_ms': 600 * 60000,
      'end_ms': 620 * 60000,
    });
    require(
      exact['ok'] == true &&
          (exact['preflight'] as Map)['bars'] == bounds!.insideMount,
      'qualified portion did not match authenticated grid count',
    );
    releaseBoundary.deleteSync();
    final controlled = session.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    require(
      controlled.state.phase == PineEmbeddedBacktestPhase.queued,
      'queued operation claimed to be active',
    );
    final observed = controlled.changes.toList();
    var queuedCompleted = false;
    final queued = normal().then((reply) {
      queuedCompleted = true;
      return reply;
    });
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.running,
    );
    require(controlled.requestPause(true), 'controlled Preview pause rejected');
    releaseBoundary.writeAsStringSync('go');
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.paused,
    );
    await waitFor(
      () => controlled.state.pause == NativeBacktestPauseState.paused,
    );
    require(
      controlled.state.confirmedProgress == 256,
      'pause snapshot did not carry the worker-confirmed count',
    );
    final reattached = await controlled.changes.first;
    require(
      reattached == controlled.state && reattached.confirmedProgress == 256,
      'reattachment did not start at the retained paused state',
    );
    final skipped = session.startControlledDeepBacktest(
      archive,
      source: '$script// cancelled while queued',
      inputs: const {},
    )!;
    final skippedResult = skipped.result.then(
      (_) => false,
      onError: (Object error) =>
          error is StateError && error.toString().contains('before dispatch'),
    );
    require(
      skipped.cancel() &&
          !skipped.cancel() &&
          !skipped.requestPause(true) &&
          skipped.state.phase == PineEmbeddedBacktestPhase.cancelQueued,
      'queued cancel was not acknowledged exactly once',
    );
    require(!queuedCompleted, 'later command bypassed the controlled job');
    require(
      controlled.requestPause(false),
      'controlled Preview resume rejected',
    );
    require(
      jsonEncode(await controlled.result) == jsonEncode(baseline),
      'controlled Preview reply changed',
    );
    require(
      jsonEncode(await queued) == jsonEncode(baseline),
      'queued reply changed',
    );
    require(
      controlled.terminal == NativeBacktestTerminal.completed,
      'controlled Preview terminal missing',
    );
    require(
      await skippedResult &&
          skipped.state.phase == PineEmbeddedBacktestPhase.cancelled &&
          skipped.state.confirmedProgress == 0 &&
          skipped.terminal == NativeBacktestTerminal.closedWithoutRun &&
          !File('$directory/unexpected_dispatch').existsSync(),
      'cancelled queued job reached the archive transport',
    );
    final afterRetirement = await controlled.changes.toList();
    require(
      afterRetirement.length == 1 && afterRetirement.single == controlled.state,
      'retired watcher did not get exactly the retained terminal snapshot',
    );
    final transitions = await observed;
    require(
      transitions.first.phase == PineEmbeddedBacktestPhase.queued &&
          transitions.any(
            (e) => e.pause == NativeBacktestPauseState.pauseRequested,
          ) &&
          transitions.any((e) => e.pause == NativeBacktestPauseState.paused) &&
          transitions
                  .where((e) => e.phase == PineEmbeddedBacktestPhase.complete)
                  .length ==
              1 &&
          transitions.last == controlled.state &&
          controlled.state.pause == NativeBacktestPauseState.unavailable,
      'retained state omitted a transition or published after retirement',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await session.dispose();
    releaseBoundary.deleteSync();
  }

  final disappearing = await launch();
  try {
    final controlled = disappearing.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    final rejected = controlled.result.then(
      (_) => false,
      onError: (Object _) => true,
    );
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.running,
    );
    require(controlled.requestPause(true), 'disposal witness pause rejected');
    releaseBoundary.writeAsStringSync('go');
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.paused,
    );
    final disposal = disappearing.dispose();
    require(
      identical(disposal, disappearing.dispose()),
      'Preview dispose is not idempotent',
    );
    await disposal;
    require(
      await rejected &&
          controlled.terminal == NativeBacktestTerminal.cancelled &&
          !controlled.requestPause(false) &&
          controlled.state.phase == PineEmbeddedBacktestPhase.cancelled,
      'Preview disposal did not retire control',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await disappearing.dispose();
    releaseBoundary.deleteSync();
  }
  final recoverable = await launch();
  final mounts = File('$directory/bootstraps');
  int mountCount() => mounts.readAsLinesSync().length;
  final mountedBefore = mountCount();
  try {
    final controlled = recoverable.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    final cancelled = controlled.result.then(
      (_) => false,
      onError: (Object _) => true,
    );
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.running,
    );
    require(controlled.requestPause(true), 'recovery witness pause rejected');
    releaseBoundary.writeAsStringSync('go');
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.paused,
    );
    final followup = recoverable.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    // Observe error early, even on a baseline where cancellation faults the FIFO.
    final resumed = followup.result.then<Object?>(
      (value) => value,
      onError: (Object error) => error,
    );
    require(controlled.cancel(), 'explicit cancel was refused');
    require(
      await cancelled &&
          controlled.state.phase == PineEmbeddedBacktestPhase.cancelled,
      'explicit cancellation did not retire without a receipt',
    );
    final next = await resumed;
    require(
      next is Map && next['ok'] == true && next['receipt']['processed'] == 620,
      'clean cancel prevented next verified run: $next',
    );
    require(
      mountCount() == mountedBefore + 2 &&
          followup.state.phase == PineEmbeddedBacktestPhase.complete,
      'retry reused old transport or did not publish a completed receipt',
    );
    final direct = await recoverable.deepBacktestRun(
      archive,
      source: script,
      inputs: const {},
    );
    require(
      jsonEncode(next) == jsonEncode(direct),
      'cancellation changed queued receipt',
    );
    require(
      !controlled.requestPause(false) && !controlled.cancel(),
      'retired control can mutate',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await recoverable.dispose();
    releaseBoundary.deleteSync();
  }

  final mixed = await launch();
  final mountsBeforeMixed = mountCount();
  try {
    final prior = await mixed.deepReplaySeek(
      {
        'provider': 'binance',
        'venue': 'spot',
        'symbol': 'BTCUSDT',
        'timeframe_ms': 60000,
        'close_ms': 120000,
      },
      source: script,
      inputs: const {},
      persist: false,
    );
    require(
      prior['ok'] == true && prior.containsKey('sealed_frame'),
      'mixed session did not dispatch real generation-zero Replay',
    );
    final controlled = mixed.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    final cancelled = controlled.result.then(
      (_) => false,
      onError: (Object _) => true,
    );
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.running,
    );
    require(controlled.requestPause(true), 'mixed session pause rejected');
    releaseBoundary.writeAsStringSync('go');
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.paused,
    );
    final queued = mixed.deepBacktestRun(
      archive,
      source: script,
      inputs: const {},
    );
    final blocked = queued.then((_) => false, onError: (Object _) => true);
    require(
      controlled.cancel() &&
          await cancelled &&
          await blocked &&
          mountCount() == mountsBeforeMixed + 1,
      'prior generation-zero Replay did not prevent transport rotation',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await mixed.dispose();
    releaseBoundary.deleteSync();
  }
  final typed = await launch();
  try {
    final progress = <int>[];
    final control = startPreviewHostBacktest(
      typed,
      archive,
      source: script,
      inputs: const {},
      onProcessed: progress.add,
    )!;
    require(
      !control.requestPause(true),
      'Preview accepted control before job acknowledgment',
    );
    await waitFor(() => control.pause == PreviewHostPause.running);
    require(
      control.requestPause(true) &&
          control.pause == PreviewHostPause.requestingPause &&
          !control.requestPause(false),
      'Preview displayed a request as an actual pause',
    );
    releaseBoundary.writeAsStringSync('go');
    await waitFor(() => control.pause == PreviewHostPause.paused);
    require(
      progress.isNotEmpty && progress.first == 256,
      'Preview did not get committed progress',
    );
    require(control.requestPause(false), 'Preview resume refused');
    final signed = await control.result;
    final reference = await typed.deepBacktestRun(
      archive,
      source: script,
      inputs: const {},
    );
    require(
      jsonEncode(signed) == jsonEncode(reference) &&
          control.pause == PreviewHostPause.unavailable &&
          !control.requestPause(true),
      'Preview adapter receipt or retirement mismatch',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await typed.dispose();
    releaseBoundary.deleteSync();
  }
  final checkpointHost = await launch();
  try {
    final identity = Map<String, Object?>.of(archive)
      ..remove('start_ms')
      ..remove('end_ms');
    final replayScope = {...identity, 'close_ms': 120000};
    final initial = await checkpointHost.deepReplaySeek(
      replayScope,
      source: script,
      inputs: const {},
      persist: false,
    );
    final frame = initial['sealed_frame'] as Map;
    final pin = frame['archive_sha256'] as String;
    final sha = frame['frame_sha256'] as String;
    final capability = await checkpointHost.deepReplayCheckpointCapability(
      identity,
      pin,
    );
    require(
      capability['ok'] == true &&
          (capability['checkpoint_confirmation'] as Map)['schema'] == 1,
      'checkpoint capability not authenticated',
    );
    final mismatch = await checkpointHost.deepReplayConfirmCheckpoint(
      replayScope,
      source: script,
      inputs: const {},
      archiveSha256: pin,
      frameSha256: 'a' * 64,
    );
    require(
      mismatch['ok'] == false && !mismatch.containsKey('sealed_frame'),
      'mismatching displayed frame could save',
    );
    final saved = await checkpointHost.deepReplayConfirmCheckpoint(
      replayScope,
      source: script,
      inputs: const {},
      archiveSha256: pin,
      frameSha256: sha,
    );
    require(
      saved['ok'] == true &&
          (saved['sealed_frame'] as Map)['checkpoint_saved'] == true &&
          (saved['sealed_frame'] as Map)['frame_sha256'] == sha,
      'exact frame was not saved',
    );
    final reopenCapability = await checkpointHost.deepReplayReopenCapability(
      identity,
      pin,
    );
    require(
      reopenCapability['ok'] == true &&
          (reopenCapability['checkpoint_reopen'] as Map)['schema'] == 1,
      'reopen capability not authenticated',
    );
    final displayedLater = await checkpointHost.deepReplaySeek(
      {...identity, 'close_ms': 240000},
      source: script,
      inputs: const {},
      persist: false,
    );
    require(
      displayedLater['ok'] == true &&
          (displayedLater['sealed_frame'] as Map)['close_ms'] == 240000,
      'later displayed close did not verify',
    );
    // The chosen date ceiling (180000) is older than the displayed close.
    // It is not executed as a separate direct seek.
    final reopened = await checkpointHost.deepReplayReopenLatest(
      {...identity, 'close_ms': 180000},
      source: script,
      inputs: const {},
      archiveSha256: pin,
    );
    final openedFrame = reopened['sealed_frame'] as Map;
    require(
      reopened['ok'] == true &&
          openedFrame['close_ms'] == 120000 &&
          openedFrame['processed'] == 0 &&
          openedFrame['frame_sha256'] == sha,
      'reopen did not return the exact signed earlier checkpoint',
    );
    String equityOf(Map frame) =>
        ((frame['strategy_step'] as Map)['post_fill'] as Map)['equity']
            as String;
    final shownFrame = displayedLater['sealed_frame'] as Map;
    require(
      equityOf(openedFrame) == equityOf(frame) &&
          (shownFrame['close_ms'] as int) > (openedFrame['close_ms'] as int),
      'comparison did not supply exact independently verified equity points',
    );
    final unchangedDisplay = await checkpointHost.deepReplaySeek(
      {...identity, 'close_ms': 240000},
      source: script,
      inputs: const {},
      persist: false,
    );
    require(
      (unchangedDisplay['sealed_frame'] as Map)['frame_sha256'] ==
          shownFrame['frame_sha256'],
      'read-only comparison changed the displayed target receipt',
    );

    final held = File('$directory/reopen_hold')..writeAsStringSync('hold');
    final entered = File('$directory/reopen_entered');
    final blocked = checkpointHost
        .deepReplayReopenLatest(
          {...identity, 'close_ms': 180000},
          source: script,
          inputs: const {},
          archiveSha256: pin,
        )
        .then((_) => false, onError: (Object error) => error is StateError);
    await waitFor(entered.existsSync);
    await checkpointHost.dispose();
    require(await blocked, 'retired checkpoint reopen exposed a reply');
    held.deleteSync();
    entered.deleteSync();
  } finally {
    await checkpointHost.dispose();
  }

  final timed = await PineEmbeddedReplay.start(
    bridgePath: bridge,
    pythonHome: home,
    modulesPath: modules,
    commandTimeout: const Duration(milliseconds: 1500),
  );
  try {
    final controlled = timed.startControlledDeepBacktest(
      archive,
      source: script,
      inputs: const {},
    )!;
    final timedOut = controlled.result.then(
      (_) => false,
      onError: (Object error) => error is TimeoutException,
    );
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.running,
    );
    require(controlled.requestPause(true), 'deadline witness pause rejected');
    releaseBoundary.writeAsStringSync('go');
    await waitFor(
      () => controlled.pauseState == NativeBacktestPauseState.paused,
    );
    require(
      await timedOut && controlled.terminal == NativeBacktestTerminal.cancelled,
      'host timeout did not cancel the paused job',
    );
  } finally {
    if (!releaseBoundary.existsSync()) releaseBoundary.writeAsStringSync('go');
    await timed.dispose();
    releaseBoundary.deleteSync();
  }
  print(
    'Existing Preview launch: controlled FIFO, exact receipt, paused disposal joined',
  );
  print(
    'ABI1 Linux Dart FFI: observed pause, identical resume, deadline and joined retirement exact',
  );
}
