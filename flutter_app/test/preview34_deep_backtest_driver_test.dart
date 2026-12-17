import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_backtest_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_replay_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/pine_runtime/preview_host_backtest_control.dart';

final _pin = 'a' * 64;
final _digest = 'b' * 64;
const _first = 0, _end = 180000, _frame = 60000;
const _scope = <String, Object?>{
  'provider': 'binance',
  'venue': 'spot',
  'symbol': 'BTCUSDT',
  'timeframe_ms': _frame,
};
const _source =
    'strategy("probe")\nif barstate.isconfirmed\n    strategy.entry("long",strategy.long)';
final _sourceSha = sha256.convert(utf8.encode(_source)).toString();
final _script = PineWorkspaceScript(
  id: 'probe',
  title: 'Probe',
  kind: PineLaneKind.strategy,
  source: _source,
);
final _window = (
  start: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  end: DateTime.fromMillisecondsSinceEpoch(_end, isUtc: true),
);
Map<String, Object?> _ack(String field, Object payload) => {
      'version': 1,
      'ok': true,
      'generation': 0,
      'cursor': null,
      'length': null,
      'running': false,
      field: payload,
    };
Map<String, Object?> _coverage({String symbol = 'BTCUSDT', int max = 100000}) =>
    _ack('coverage', {
      ..._scope,
      'symbol': symbol,
      'first_open_ms': _first,
      'end_ms': _end,
      'rows': 3,
      'max_run_bars': max,
      'archive_sha256': _pin,
    });
Map<String, Object?> _receipt({
  String? archiveSha,
  String? sourceSha,
  int processed = 3,
}) =>
    _ack('receipt', {
      ..._scope,
      'start_ms': _first,
      'end_ms': _end,
      'processed': processed,
      'sha256': _digest,
      'source_sha256': sourceSha ?? _sourceSha,
      'input_sha256': _digest,
      'market_sha256': _digest,
      'archive_sha256': archiveSha ?? _pin,
      'fills': 2,
      'closed_trades': 1,
      'final_equity': '100.02',
      'final_net_profit': '0.01',
      'final_open_profit': '0.01',
      'max_drawdown': '0.12',
    });

Map<String, Object?> _replayFrame({bool future = false}) =>
    _ack('sealed_frame', {
      ..._scope,
      'close_ms': _frame * 2,
      'cursor': 2,
      'archive_sha256': _pin,
      'source_sha256': _sourceSha,
      'frame_sha256': _digest,
      'checkpoint_cursor': 1,
      'checkpoint_saved': false,
      'processed': 1,
      'rows': [
        [0, _frame, '100', '101', '99', '100', '1'],
        [_frame, _frame * (future ? 3 : 2), '100', '101', '99', '100', '1'],
      ],
      'tick': {'bar_index': 1, 'confirmed': true},
      'strategy_step': {
        'time': _frame,
        'time_close': _frame * 2,
        'post_fill': {'equity': '100.02'},
      },
    });

class _Worker implements PreviewDeepHistoryWorker, PreviewDeepReplayWorker {
  _Worker({this.coverage, this.terminal, this.retirement, this.archiveReplay});
  final Map<String, Object?>? coverage;
  final Future<Map<String, Object?>>? terminal;
  final Completer<void>? retirement;
  final Map<String, Object?>? archiveReplay;
  bool? requestedPersist;
  Map<String, Object?>? query;
  String? submittedSource;
  var disposals = 0;

  @override
  Future<Map<String, Object?>> deepBacktestCoverage(
    Map<String, Object?> scope,
  ) async {
    query = scope;
    return coverage ?? _coverage();
  }

  @override
  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
  }) async {
    query = scope;
    submittedSource = source;
    return terminal == null ? _receipt() : await terminal!;
  }

  @override
  Future<Map<String, Object?>> deepReplaySeek(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
  }) async {
    query = scope;
    submittedSource = source;
    requestedPersist = persist;
    return archiveReplay ?? _replayFrame();
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await retirement?.future;
  }
}

class _ProgressWorker extends _Worker
    implements PreviewDeepHistoryProgressWorker {
  _ProgressWorker({required super.terminal, super.retirement});
  void Function(int)? report;
  @override
  Future<Map<String, Object?>> deepBacktestRunWithProgress(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required void Function(int) onProcessed,
  }) {
    report = onProcessed;
    return deepBacktestRun(scope, source: source, inputs: inputs);
  }
}

class _ControlledFixture implements PreviewHostBacktestControl {
  final completion = Completer<Map<String, Object?>>();
  @override
  Future<Map<String, Object?>> get result => completion.future;
  @override
  var pause = PreviewHostPause.running;
  @override
  bool requestPause(bool paused) {
    pause = paused ? PreviewHostPause.requestingPause : PreviewHostPause.requestingResume;
    return true;
  }
}

class _ControlledWorker extends _Worker implements PreviewDeepHistoryControlledWorker {
  _ControlledWorker(this.control);
  final _ControlledFixture? control;
  final started = Completer<void>();
  var fallback = 0;
  @override
  PreviewHostBacktestControl? startControlledBacktest(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required void Function(int) onProcessed,
  }) {
    query = scope;
    submittedSource = source;
    started.complete();
    return control;
  }

  @override
  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
  }) {
    fallback++;
    return super.deepBacktestRun(scope, source: source, inputs: inputs);
  }
}

class _PreflightWorker extends _Worker
    implements PreviewDeepHistoryPreflightWorker {
  _PreflightWorker(this.answer);
  final Future<Map<String, Object?>> answer;
  Map<String, Object?>? selection;

  @override
  Future<Map<String, Object?>> deepBacktestPreflight(
    Map<String, Object?> scope,
    Map<String, Object?> selection,
  ) {
    query = scope;
    this.selection = selection;
    return answer;
  }
}

Map<String, Object?> _preflight({String? pin, int covered = 2}) =>
    _ack('preflight', {
      ..._scope,
      'horizon': 'custom',
      'start_ms': 60000,
      'end_ms': 180000,
      'bars': 2,
      'covered_bars': covered,
      'uncovered_bars': 0,
      'max_run_bars': 100000,
      'blocked_by': [],
      'archive_sha256': pin ?? _pin,
    });

Map<String, Object?> _oneFrame({String? archive}) {
  final result = _replayFrame();
  final frame = result['sealed_frame']! as Map<String, Object?>;
  final rows = frame['rows']! as List;
  frame.addAll({
    'close_ms': _frame,
    'cursor': 1,
    'archive_sha256': archive ?? _pin,
    'checkpoint_cursor': null,
    'processed': 1,
    'rows': [rows.first],
    'tick': {'bar_index': 0, 'confirmed': true},
    'strategy_step': {
      'time': 0, 'time_close': _frame, 'post_fill': {'equity': '100.01'},
    },
  });
  return result;
}

class _AdjacentWorker extends _Worker implements PreviewDeepAdjacentReplayWorker {
  _AdjacentWorker(this.reply) : super(archiveReplay: _oneFrame());
  final Map<String, Object?> reply;
  int seeks = 0, steps = 0;
  String? direction, archive;

  @override
  Future<Map<String, Object?>> deepReplayStep(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
    required String direction,
    required String archiveSha256,
  }) async {
    query = scope;
    steps++;
    this.direction = direction;
    archive = archiveSha256;
    return reply;
  }

  @override
  Future<Map<String, Object?>> deepReplaySeek(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
  }) {
    seeks++;
    return super.deepReplaySeek(scope, source: source, inputs: inputs, persist: persist);
  }
}

class _CheckpointWorker extends _Worker implements PreviewDeepCheckpointConfirmationWorker {
  String? displayedFrame;
  @override
  Future<Map<String, Object?>> deepReplayCheckpointCapability(
    Map<String, Object?> series, String archiveSha256,
  ) async => _ack('checkpoint_confirmation', {
    ...series, 'archive_sha256': archiveSha256, 'schema': 1,
  });
  @override
  Future<Map<String, Object?>> deepReplayConfirmCheckpoint(
    Map<String, Object?> series, {
    required String source, required Map<String, Object?> inputs,
    required String archiveSha256, required String frameSha256,
  }) async {
    displayedFrame = frameSha256;
    query = series;
    requestedPersist = true;
    final response = _replayFrame();
    (response['sealed_frame']! as Map<String, Object?>)['checkpoint_saved'] = true;
    return response;
  }
}

class _ReopenWorker extends _CheckpointWorker implements PreviewDeepCheckpointReopenWorker {
  _ReopenWorker({this.future = false});
  final bool future;

  @override
  Future<Map<String, Object?>> deepReplayReopenCapability(
    Map<String, Object?> series, String archiveSha256,
  ) async => _ack('checkpoint_reopen', {...series, 'archive_sha256': archiveSha256, 'schema': 1});

  @override
  Future<Map<String, Object?>> deepReplayReopenLatest(
    Map<String, Object?> series, {
    required String source, required Map<String, Object?> inputs, required String archiveSha256,
  }) async {
    query = series;
    final reply = future ? _replayFrame() : _oneFrame();
    final frame = reply['sealed_frame'] as Map<String, Object?>;
    frame.addAll({'checkpoint_cursor': future ? 2 : 1, 'checkpoint_saved': true, 'processed': 0});
    return reply;
  }
}

void main() {
  test('checkpoint comparison uses earlier ceiling and does not change verified cursor', () async {
    final mount = _Worker(), seen = _ReopenWorker(), compare = _ReopenWorker();
    final pool = [mount, seen, compare].iterator;
    final backtest = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
      worker: () async { pool.moveNext(); return pool.current; },
      cancellation: PreviewDeepCancellation(), current: () => true,
    ))!;
    final archive = backtest.createSealedReplay()! as Preview34VerifiedStrategyReplayDriver;
    final ability = archive as Preview34CheckpointComparisonDriver;
    expect(ability.canCompareCheckpoint, isFalse);
    await archive.read(2 * _frame);
    final unchanged = archive.outcome;
    expect(ability.canCompareCheckpoint, isTrue);
    final compared = await ability.compareCheckpoint(2 * _frame);
    expect(compare.query!['close_ms'], _frame);
    expect(compared.checkpoint.closeUtcMs, _frame);
    expect(compared.displayed.closeUtcMs, 2 * _frame);
    expect(archive.outcome, unchanged);
  });

  test('saved Replay reopen accepts an earlier exact ceiling and refuses a future frame', () async {
    final seen = _ReopenWorker(), reopen = _ReopenWorker(), future = _ReopenWorker(future: true);
    final pool = [_Worker(), seen, reopen, future].iterator;
    final backtest = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
      worker: () async { pool.moveNext(); return pool.current; },
      cancellation: PreviewDeepCancellation(), current: () => true,
    ))!;
    final archive = backtest.createSealedReplay()!;
    final capability = archive as Preview34CheckpointReopenDriver;
    expect(capability.canReopenCheckpoint, isFalse);
    await archive.read(2 * _frame);
    expect(capability.canReopenCheckpoint, isTrue);
    final restored = await capability.reopenLatestCheckpoint(_frame);
    expect(restored.last.closeUtcMs, _frame);
    expect(reopen.query, {..._scope, 'close_ms': _frame});
    await expectLater(capability.reopenLatestCheckpoint(_frame), throwsA(isA<PreviewDeepFailure>()));
    expect(future.query, {..._scope, 'close_ms': _frame});
    expect(reopen.query, {..._scope, 'close_ms': _frame});
    expect(capability.canReopenCheckpoint, isTrue);
  });

  for (final mode in ['qualified', 'wrong archive', 'unsupported']) {
    test('controlled driver only publishes the verified receipt: $mode', () async {
      final control = mode == 'unsupported' ? null : _ControlledFixture();
      final worker = _ControlledWorker(control);
      final mounts = [_Worker(), worker];
      var n = 0;
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
        worker: () async => mounts[n++], cancellation: PreviewDeepCancellation(),
        current: () => true,
      ))!;
      final token = PreviewDeepCancellation();
      final published = <int>[];
      final pending = driver.run(_window, cancellation: token, onProcessed: published.add);
      await worker.started.future;
      expect(worker.submittedSource, _source);
      expect(worker.query, {..._scope, 'start_ms': _first, 'end_ms': _end});
      if (control != null) {
        expect(token.pause, PreviewHostPause.running);
        expect(token.requestPause(true), isTrue);
        expect(token.pause, PreviewHostPause.requestingPause);
        control.completion.complete(_receipt(
          archiveSha: mode == 'wrong archive' ? _digest : null,
        ));
      }
      if (mode == 'wrong archive') {
        await expectLater(pending, throwsA(isA<PreviewDeepFailure>()));
        expect(published, isEmpty);
      } else {
        expect((await pending).processed, 3);
        expect(published, [3]);
      }
      expect(token.pause, PreviewHostPause.unavailable);
      expect(token.requestPause(false), isFalse);
      expect(worker.fallback, control == null ? 1 : 0);
      expect(mounts.map((item) => item.disposals), everyElement(1));
    });
  }

  for (final mode in ['verified', 'legacy', 'stale', 'wrong archive', 'wrong close']) {
    test('adjacent archive Replay checks exact frame and uses fallback only for legacy: $mode', () async {
      final reply = switch (mode) {
        'verified' => _oneFrame(),
        'wrong archive' => _oneFrame(archive: _digest),
        'wrong close' => _replayFrame(),
        _ => <String, Object?>{
          'version': 1, 'ok': false, 'generation': 0, 'cursor': null,
          'error': {
            'type': 'ContractError',
            'message': mode == 'legacy' ? 'unknown Replay command' : 'stale sealed Replay archive',
          },
        },
      };
      final adjacent = _AdjacentWorker(reply);
      final workers = [_Worker(), _Worker(), adjacent];
      var current = 0;
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
        worker: () async => workers[current++],
        cancellation: PreviewDeepCancellation(), current: () => true,
      ))!;
      final archive = driver.createSealedReplay()!;
      expect((await archive.read(2*_frame)).last.closeUtcMs, 2*_frame);
      final stepping = archive as Preview34AdjacentStrategyReplayDriver;
      final result = stepping.stepVerified(2*_frame, forward: false);
      if (mode == 'verified' || mode == 'legacy') {
        expect((await result).last.closeUtcMs, _frame);
      } else {
        await expectLater(result, throwsA(isA<PreviewDeepFailure>()));
        expect((archive as Preview34VerifiedStrategyReplayDriver).outcome, isNull);
      }
      expect(adjacent.steps, 1);
      expect(adjacent.seeks, mode == 'legacy' ? 1 : 0);
      expect(adjacent.query!['close_ms'], mode == 'legacy' ? _frame : 2*_frame);
      expect(adjacent.direction, 'backward');
      expect(adjacent.archive, _pin);
      expect(adjacent.disposals, 1);
    });
  }

  test('preflight is additive and accepts only exact current archive answers', () async {
    final stale = Completer<Map<String, Object?>>();
    final valid = _PreflightWorker(Future.value(_preflight()));
    final wrongPin = _PreflightWorker(Future.value(_preflight(pin: _digest)));
    final wrongCount = _PreflightWorker(Future.value(_preflight(covered: 1)));
    final legacyDispatch = _PreflightWorker(Future.value({
      'version': 1,
      'generation': 0,
      'ok': false,
      'error': {'type': 'ContractError', 'message': 'unknown Replay command'},
    }));
    final workers = <_Worker>[
      _Worker(), _Worker(), legacyDispatch, valid, wrongPin, wrongCount,
      _PreflightWorker(stale.future),
    ];
    var n = 0;
    var current = true;
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
      worker: () async => workers[n++], cancellation: PreviewDeepCancellation(),
      current: () => current,
    ))!;
    Future<PreviewDeepVerifiedPreflight?> query() => driver.preflight(
      horizon: 'custom',
      customStart: DateTime.fromMillisecondsSinceEpoch(60000, isUtc: true),
      cancellation: PreviewDeepCancellation(),
    );
    expect(await query(), isNull); // Legacy client wrapper.
    expect(await query(), isNull); // Existing ABI with an old Python worker.
    final exact = (await query())!;
    expect((exact.candles, exact.coveredCandles, exact.uncoveredCandles), (2, 2, 0));
    expect(valid.selection, {'horizon': 'custom', 'start_ms': 60000});
    expect(valid.query, _scope);
    expect(await query(), isNull);
    expect(await query(), isNull);
    final pending = query();
    await Future<void>.delayed(Duration.zero);
    current = false;
    stale.complete(_preflight());
    expect(await pending, isNull);
    expect(workers.map((worker) => worker.disposals), everyElement(1));
    expect(workers.map((worker) => worker.submittedSource), everyElement(isNull));
  });

  test('completed job never leaks partial progress during or after retirement', () async {
    const fullRows = 620;
    final completion = Completer<Map<String, Object?>>();
    final retirement = Completer<void>();
    final run = _ProgressWorker(terminal: completion.future, retirement: retirement);
    final mount = _Worker(coverage: _ack('coverage', {
      ..._scope,
      'first_open_ms': 0,
      'end_ms': fullRows * _frame,
      'rows': fullRows,
      'max_run_bars': 100000,
      'archive_sha256': _pin,
    }));
    var acquired = 0;
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
      worker: () async => acquired++ == 0 ? mount : run,
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    ))!;
    final seen = <int>[];
    final result = driver.run((
      start: _window.start,
      end: DateTime.fromMillisecondsSinceEpoch(fullRows * _frame, isUtc: true),
    ), cancellation: PreviewDeepCancellation(), onProcessed: seen.add);
    await Future<void>.delayed(Duration.zero);
    run.report!(256);
    final beforeReply = List<int>.of(seen);
    final reply = _receipt(processed: fullRows);
    (reply['receipt'] as Map<String, Object?>)['end_ms'] = fullRows * _frame;
    completion.complete(reply);
    await Future<void>.delayed(Duration.zero);
    final retired = run.disposals;
    run.report!(512);
    final duringRetirement = List<int>.of(seen);
    retirement.complete();
    expect((await result).processed, fullRows);
    run.report!(256);
    expect(retired, 1);
    expect(beforeReply, [256]);
    expect(duringRetirement, [256]);
    expect(seen, [256, fullRows]);
  });

  test(
    'partial native progress is shown but canceled or stale counts are ignored',
    () async {
      final stop = PreviewDeepCancellation();
      final completion = Completer<Map<String, Object?>>();
      final run = _ProgressWorker(terminal: completion.future);
      const fullRows = 620;
      final mount = _Worker(
        coverage: _ack('coverage', {
          ..._scope,
          'first_open_ms': 0,
          'end_ms': fullRows * _frame,
          'rows': fullRows,
          'max_run_bars': 100000,
          'archive_sha256': _pin,
        }),
      );
      var acquired = 0;
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT',
        timeframeMs: _frame,
        script: _script,
        worker: () async => acquired++ == 0 ? mount : run,
        cancellation: PreviewDeepCancellation(),
        current: () => true,
      ))!;
      final seen = <int>[];
      final result = driver.run(
        (
          start: _window.start,
          end: DateTime.fromMillisecondsSinceEpoch(
            fullRows * _frame,
            isUtc: true,
          ),
        ),
        cancellation: stop,
        onProcessed: seen.add,
      );
      final checked = expectLater(
        result,
        throwsA(
          isA<PreviewDeepFailure>().having(
            (e) => e.kind,
            'kind',
            PreviewDeepFailureKind.cancelled,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      run.report!(256);
      expect(seen, [256]);
      stop.cancel();
      run.report!(512);
      completion.complete(_receipt());
      await checked;
      expect(seen, [256]);
    },
  );

  for (final invalid in [256, 513, 620]) {
    test('receipt cannot hide invalid native progress: $invalid', () async {
      const fullRows = 620;
      final completion = Completer<Map<String, Object?>>();
      final worker = _ProgressWorker(terminal: completion.future);
      final mount = _Worker(coverage: _ack('coverage', {
        ..._scope,
        'first_open_ms': 0,
        'end_ms': fullRows * _frame,
        'rows': fullRows,
        'max_run_bars': 100000,
        'archive_sha256': _pin,
      }));
      var acquired = 0;
      final token = PreviewDeepCancellation();
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT', timeframeMs: _frame, script: _script,
        worker: () async => acquired++ == 0 ? mount : worker,
        cancellation: token, current: () => true,
      ))!;
      final seen = <int>[];
      final pending = expectLater(driver.run((
        start: _window.start,
        end: DateTime.fromMillisecondsSinceEpoch(fullRows * _frame, isUtc: true),
      ), cancellation: token, onProcessed: seen.add),
          throwsA(isA<PreviewDeepFailure>().having(
            (e) => e.kind, 'kind', PreviewDeepFailureKind.engine,
          )));
      await Future<void>.delayed(Duration.zero);
      worker.report!(512); // Coalescing can skip the first boundary.
      worker.report!(512); // Duplicate callbacks do not republish.
      worker.report!(invalid);
      worker.report!(512); // A valid callback cannot clear the fault.
      final reply = _receipt(processed: fullRows);
      (reply['receipt'] as Map<String, Object?>)['end_ms'] = fullRows * _frame;
      completion.complete(reply);
      await pending;
      expect(seen, [512]);
      expect(token.requested, isFalse);
      expect(worker.disposals, 1);
    });
  }

  test('a transport deadline is not a user cancellation', () async {
    final pending = Completer<Map<String, Object?>>();
    final mount = _Worker();
    final run = _Worker(terminal: pending.future);
    var acquired = 0;
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT',
      timeframeMs: _frame,
      script: _script,
      worker: () async => acquired++ == 0 ? mount : run,
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    ))!;
    final result = driver.run(
      _window,
      cancellation: PreviewDeepCancellation(),
      onProcessed: (_) => fail('timeout reported progress'),
    );
    final checked = expectLater(
      result,
      throwsA(
        isA<PreviewDeepFailure>().having(
          (e) => e.kind,
          'kind',
          PreviewDeepFailureKind.deadline,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    pending.completeError(TimeoutException('internal'));
    await checked;
    expect(run.disposals, 1);
  });

  test(
      'monthly risk is bound to eligible exact UTC closes inside the admitted window',
      () async {
    const day = Duration.millisecondsPerDay;
    final start = DateTime.utc(2025, 12, 31);
    final end = DateTime.utc(2026, 3, 2);
    final first = DateTime.utc(2026).millisecondsSinceEpoch;
    final last = DateTime.utc(2026, 3).millisecondsSinceEpoch;
    final count = end.difference(start).inDays;
    final witnessed = <String, Object?>{
      'months': 2,
      'start_ms': first,
      'end_ms': last,
      'sharpe': '-0.0166666666666667',
      'sortino': '-0.023183828891',
    };

    Future<PreviewDeepReceipt> read(Object? metrics,
        {bool include = true}) async {
      final caps = _coverage();
      (caps['coverage'] as Map<String, Object?>).addAll({
        'timeframe_ms': day,
        'first_open_ms': start.millisecondsSinceEpoch,
        'end_ms': end.millisecondsSinceEpoch,
        'rows': count,
      });
      final terminal = _receipt(processed: count);
      (terminal['receipt'] as Map<String, Object?>).addAll({
        'timeframe_ms': day,
        'start_ms': start.millisecondsSinceEpoch,
        'end_ms': end.millisecondsSinceEpoch,
        if (include) 'monthly_risk': metrics,
      });
      final mount = _Worker(coverage: caps);
      final reply = _Worker(terminal: Future.value(terminal));
      var acquired = 0;
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT',
        timeframeMs: day,
        script: _script,
        worker: () async => acquired++ == 0 ? mount : reply,
        cancellation: PreviewDeepCancellation(),
        current: () => true,
      ))!;
      return driver.run((start: start, end: end),
          cancellation: PreviewDeepCancellation(), onProcessed: (_) {});
    }

    final receipt = await read(witnessed);
    final risk = receipt.broker!.monthlyRisk!;
    expect(risk.count, 2);
    expect(risk.firstUtcMs, first);
    expect(risk.endUtcMs, last);
    expect(risk.sharpe, closeTo(-.0166666666666667, 1e-14));
    expect(risk.sortino, closeTo(-.023183828891, 1e-14));
    expect(
        (await read({...witnessed, 'sharpe': null}))
            .broker!
            .monthlyRisk!
            .sharpe,
        isNull);
    expect((await read(null, include: false)).broker!.monthlyRisk, isNull);
    for (final bad in [
      null,
      {...witnessed, 'months': 3},
      {...witnessed, 'end_ms': last + day},
      {...witnessed, 'end_ms': DateTime.utc(2026, 4).millisecondsSinceEpoch},
      {...witnessed, 'start_ms': first - day},
      {...witnessed, 'sharpe': '1e3000'},
      {...witnessed, 'sortino': 0.1},
      {...witnessed, 'future': false},
    ]) {
      await expectLater(
          read(bad),
          throwsA(isA<PreviewDeepFailure>().having(
            (failure) => failure.kind,
            'kind',
            PreviewDeepFailureKind.engine,
          )));
    }
  });

  test('qualifies complete bounded equity samples only', () async {
    Future<PreviewDeepReceipt> evaluate(Object? curve) async {
      final raw = _receipt();
      (raw['receipt']! as Map<String, Object?>)['equity_curve'] = curve;
      final mount = _Worker();
      final run = _Worker(terminal: Future.value(raw));
      var acquired = 0;
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT',
        timeframeMs: _frame,
        script: _script,
        worker: () async => acquired++ == 0 ? mount : run,
        cancellation: PreviewDeepCancellation(),
        current: () => true,
      ))!;
      return driver.run(
        _window,
        cancellation: PreviewDeepCancellation(),
        onProcessed: (_) {},
      );
    }

    final points = [
      {'open_ms': 0, 'equity': '100.01'},
      {'open_ms': _frame * 2, 'equity': '100.02'},
    ];
    final confirmed = await evaluate(points);
    expect(confirmed.broker!.equityCurve, [
      (openMs: 0, equity: 100.01, drawdown: null),
      (openMs: _frame * 2, equity: 100.02, drawdown: null),
    ]);
    expect(() => confirmed.broker!.equityCurve.clear(), throwsUnsupportedError);
    final withDrawdown = await evaluate([
      {...points.first, 'drawdown': '0'},
      {...points.last, 'drawdown': '0'},
    ]);
    expect(withDrawdown.broker!.equityCurve.last.drawdown, 0);
    for (final bad in [
      [
        points.first,
        {...points.last, 'drawdown': '0'}
      ],
      [
        {...points.first, 'drawdown': '0'},
        points.last
      ],
      [
        {...points.first, 'drawdown': '0'},
        {...points.last, 'drawdown': '-1'}
      ],
      [
        {...points.first, 'drawdown': '0'},
        {...points.last, 'drawdown': '99999'}
      ],
      null,
      [],
      [points.first],
      [points.last],
      [points.last, points.first],
      [points.first, points.first, points.last],
      [
        points.first,
        {'open_ms': 2, 'equity': '100.02'},
        points.last,
      ],
      [
        points.first,
        points.last,
        {'open_ms': _end, 'equity': '100.02'},
      ],
      [
        points.first,
        {'open_ms': _frame * 2, 'equity': '100.020'},
      ],
      [
        {'open_ms': 0, 'equity': '1e1000'},
        points.last,
      ],
      List.filled(257, points.first),
    ]) {
      await expectLater(
        evaluate(bad),
        throwsA(
          isA<PreviewDeepFailure>().having(
            (e) => e.kind,
            'kind',
            PreviewDeepFailureKind.engine,
          ),
        ),
      );
    }
  });

  test(
      'strategy replay uses the mounted scope, explicit persist and verified broker point',
      () async {
    final mounted = _Worker();
    final current = _CheckpointWorker();
    final writer = _CheckpointWorker();
    final future = _Worker(archiveReplay: _replayFrame(future: true));
    final pool = [mounted, current, writer, future].iterator;
    final backtest = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT',
      timeframeMs: _frame,
      script: _script,
      worker: () async {
        if (!pool.moveNext()) throw StateError('unexpected worker acquire');
        return pool.current;
      },
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    ))!;
    final driver =
        backtest.createSealedReplay()! as Preview34VerifiedStrategyReplayDriver;
    await expectLater(driver.readVerified(_frame * 2, persist: true),
        throwsA(isA<PreviewDeepFailure>()));
    final visible = await driver.readVerified(_frame * 2, persist: false);
    expect((driver as Preview34CheckpointConfirmationDriver).canConfirmCheckpoint, isTrue);
    await driver.readVerified(_frame * 2, persist: true);
    expect(writer.displayedFrame, _digest);
    expect(visible.last.closeUtcMs, _frame * 2);
    expect(driver.outcome?.anchor, 1);
    expect(driver.outcome?.equity, '100.02');
    expect(current.requestedPersist, isFalse);
    expect(writer.requestedPersist, isTrue);
    expect(current.query, {..._scope, 'close_ms': _frame * 2});
    expect(current.query, isNot(contains('rows')));
    await expectLater(driver.read(_frame * 2), throwsFormatException);
    expect(future.requestedPersist, isFalse);
    expect(driver.outcome, isNull);
    expect(future.disposals, 1);
    driver.close();
  });

  test(
      'real driver boundary binds mounted identity, scope, source and archive edition',
      () async {
    final mount = _Worker(), run = _Worker();
    var acquired = 0;
    final driver = await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT',
      timeframeMs: _frame,
      script: _script,
      worker: () async => acquired++ == 0 ? mount : run,
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    );
    expect(driver!.coverage.candles, 3);
    expect(mount.query, _scope);
    expect(mount.disposals, 1);
    final progress = <int>[];
    final report = await driver.run(
      _window,
      cancellation: PreviewDeepCancellation(),
      onProcessed: progress.add,
    );
    expect(progress, [3]);
    expect(run.disposals, 1);
    expect(run.query, {..._scope, 'start_ms': _first, 'end_ms': _end});
    expect(run.submittedSource, _source);
    expect(report.sha256, _digest);
    expect(report.marketProvenance!.archiveSha256, _pin);
    expect(report.marketProvenance!.marketSha256, _digest);
    expect(report.broker!.closedTrades, 1);
  });

  test(
    'unmounted, wrong identity, and widened budget are never admitted',
    () async {
      for (final context in [
        _coverage(symbol: 'ETHUSDT'),
        _coverage(max: 100001),
        {
          'version': 1,
          'generation': 0,
          'ok': false,
          'cursor': null,
          'error': {
            'type': 'ContractError',
            'message': 'trusted Android history is not mounted',
          },
        },
      ]) {
        final worker = _Worker(coverage: context);
        expect(
          await Preview34DeepBacktestDriver.discover(
            spotSymbol: 'BTCUSDT',
            timeframeMs: _frame,
            script: _script,
            worker: () async => worker,
            cancellation: PreviewDeepCancellation(),
            current: () => true,
          ),
          isNull,
        );
        expect(worker.disposals, 1);
      }
      expect(
        await Preview34DeepBacktestDriver.discover(
          spotSymbol: 'XAUUSD',
          timeframeMs: _frame,
          script: _script,
          worker: () async =>
              throw StateError('unsupported source may not reach worker'),
          cancellation: PreviewDeepCancellation(),
          current: () => true,
        ),
        isNull,
      );
    },
  );

  test(
      'changed archive, changed private source, and partial result publish nothing',
      () async {
    for (final result in [
      _receipt(archiveSha: _digest),
      _receipt(sourceSha: _digest),
      _receipt(processed: 2),
    ]) {
      var calls = 0;
      final run = _Worker(terminal: Future.value(result));
      final driver = (await Preview34DeepBacktestDriver.discover(
        spotSymbol: 'BTCUSDT',
        timeframeMs: _frame,
        script: _script,
        worker: () async => calls++ == 0 ? _Worker() : run,
        cancellation: PreviewDeepCancellation(),
        current: () => true,
      ))!;
      final progress = <int>[];
      await expectLater(
        driver.run(
          _window,
          cancellation: PreviewDeepCancellation(),
          onProcessed: progress.add,
        ),
        throwsA(
          isA<PreviewDeepFailure>().having(
            (e) => e.kind,
            'kind',
            PreviewDeepFailureKind.engine,
          ),
        ),
      );
      expect(progress, isEmpty);
      expect(run.disposals, 1);
    }
  });

  test(
      'cancellation suppresses late success and holds worker lease through retirement',
      () async {
    final terminal = Completer<Map<String, Object?>>();
    final retirement = Completer<void>();
    final run = _Worker(terminal: terminal.future, retirement: retirement);
    final mount = _Worker();
    var opened = 0;
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT',
      timeframeMs: _frame,
      script: _script,
      worker: () async => opened++ == 0 ? mount : run,
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    ))!;
    final cancel = PreviewDeepCancellation();
    final progress = <int>[];
    final awaiting = driver.run(
      _window,
      cancellation: cancel,
      onProcessed: progress.add,
    );
    final expectation = expectLater(
      awaiting,
      throwsA(
        isA<PreviewDeepFailure>().having(
          (e) => e.kind,
          'kind',
          PreviewDeepFailureKind.cancelled,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(run.disposals, 1);
    terminal.complete(_receipt());
    await expectLater(
      driver.run(
        _window,
        cancellation: PreviewDeepCancellation(),
        onProcessed: (_) {},
      ),
      throwsA(isA<PreviewDeepFailure>()),
    );
    retirement.complete();
    await expectation;
    expect(progress, isEmpty);
    expect(opened, 2);
  });
}
