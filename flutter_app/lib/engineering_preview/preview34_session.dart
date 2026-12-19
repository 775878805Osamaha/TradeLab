import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_embedded_replay.dart';
import '../pine_runtime/preview_host_backtest_control.dart';
import '../pine_runtime/pine_embedded_index_report.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_runtime_service.dart';
import '../pine_runtime/pine_workspace.dart';
import 'preview34_closed_candles.dart';
import 'preview34_deep_backtest_driver.dart';
import 'preview_deep_backtest.dart';
import 'preview_fixture.dart';
import 'preview_operation_metrics.dart';
import 'preview_replay_worker_lease.dart';
import 'preview_strategy_intake.dart';

export 'preview34_closed_candles.dart' show preview34Timeframes;

class Preview34LoadError implements Exception {
  const Preview34LoadError(this.message);
  final String message;
}

const _platform = MethodChannel('tradelab.engineering33');

/// App-owned input boundary. A local file is never a provider price.
Future<PreviewFixture> preview34LoadMarket(
  TradeSymbol symbol,
  String interval,
  Preview34ClosedCandles api, {
  int? beforeUtcMs,
}) async {
  final rows = await api.load(symbol, interval, beforeUtcMs: beforeUtcMs);
  final minutes = preview34Timeframes[interval]!;
  final duration = 60000 * minutes;
  final candles = List<PineChartCandle>.unmodifiable([
    for (final row in rows)
      PineChartCandle(row.candle, row.timestamp, row.timestamp + duration),
  ]);
  PineChartPrefix.freeze(candles);
  return PreviewFixture(
    'Binance · شموع مغلقة',
    'BINANCE:${symbol.code}',
    interval == '1D' ? '1D' : '$minutes',
    candles,
    const [],
    null,
  );
}

/// A privately selected document is only an execution candidate. Bind the
/// first published result to the actual local script, mode and closed prefix;
/// file admission alone cannot replace a usable chart.
bool isCompletedPrivatePreview(
  PreviewFixture expected,
  List<PineWorkspaceLane> lanes,
) {
  final source = expected.script;
  final candles = expected.previewCandles;
  if (source == null || candles.isEmpty || lanes.length != 1) return false;
  final lane = lanes.single;
  final run = lane.run;
  if (!identical(lane.script, source) ||
      !source.enabled ||
      lane.error != null ||
      run == null ||
      run.symbol != expected.symbol ||
      run.timeframe != expected.timeframe ||
      run.ownerCoverage != expected.ownerCoverage ||
      !run.matchesInputs(source.inputs) ||
      !run.matchesFeeds(expected.previewFeeds) ||
      run.revealed.length != candles.length) {
    return false;
  }
  final result = run.result;
  final cursor = result.cursor;
  if (result.sourceSha256 !=
          sha256.convert(utf8.encode(source.source)).toString() ||
      cursor['mode'] != 'historical' ||
      cursor['confirmed'] != true ||
      cursor['bar_index'] != candles.length - 1 ||
      cursor['last_committed_open_ms'] != candles.last.openUtcMs ||
      cursor['updates'] != candles.length ||
      result.events.length != candles.length) {
    return false;
  }
  for (var i = 0; i < candles.length; i++) {
    final candle = candles[i];
    final event = result.events[i];
    final tick = event['tick'];
    if (!candle.confirmed ||
        !identical(run.revealed[i], candle) ||
        event['time'] != candle.openUtcMs ||
        event['time_close'] != candle.closeUtcMs ||
        tick is! Map<String, Object?> ||
        tick['confirmed'] != true ||
        tick['bar_index'] != i) {
      return false;
    }
  }
  return true;
}

/// Report only a typed quota error belonging to the selected local script.
/// The count at rejection is a lower bound, not a complete graph census.
PineLogicalCellLimit? preview34PrivateLogicalLimit(
  PreviewFixture expected,
  List<PineWorkspaceLane> lanes,
) {
  final script = expected.script;
  if (script == null || !script.enabled || lanes.length != 1) return null;
  final lane = lanes.single;
  if (!identical(lane.script, script) || lane.run != null) return null;
  final error = lane.error;
  return error is PineDiagnostic ? error.logicalCellLimit : null;
}

final _fixedSupplementalFrame = RegExp(r'^([1-9][0-9]{0,3})(S?)$');

/// Build the existing Replay v2 series envelope off the UI isolate. Validate
/// the full selected session, not the chart's 256-row historical preview.
/// No companion row is clipped or filled. The Replay worker must still
/// verify these inputs and only expose rows closed at each confirmed cursor.
Map<String, Object?> preparePreview34ReplaySeries(PreviewFixture fixture) {
  if (fixture.candles.isEmpty ||
      fixture.candles.length > pineEmbeddedMaxRows ||
      fixture.feeds.length > 8) {
    throw const FormatException('Replay input outside verified preview scope');
  }
  final lastClose = fixture.candles.last.closeUtcMs;
  final durations = <(String, int)>{};
  var rows = 0;
  for (final feed in fixture.feeds) {
    final frame = _fixedSupplementalFrame.firstMatch(feed.timeframe);
    if (frame == null) {
      throw const FormatException('Replay requires fixed companion intervals');
    }
    final duration =
        int.parse(frame[1]!) * (frame[2] == 'S' ? 1000 : 60000);
    if (!durations.add((feed.symbol, duration))) {
      throw const FormatException('Duplicate Replay companion interval');
    }
    rows += feed.bars.length;
    if (feed.bars.isEmpty || rows > 100000) {
      throw const FormatException('Replay companion rows exceed wire limits');
    }
    var previousClose = 0;
    for (final bar in feed.bars) {
      if (!bar.confirmed ||
          bar.openUtcMs < previousClose ||
          bar.openUtcMs % duration != 0 ||
          bar.closeUtcMs - bar.openUtcMs != duration ||
          bar.closeUtcMs > lastClose) {
        throw const FormatException('Replay companion is outside the sealed session');
      }
      previousClose = bar.closeUtcMs;
    }
  }
  return <String, Object?>{
    'symbol': fixture.symbol,
    'timeframe': fixture.timeframe,
    'rows': [for (final row in fixture.candles) row.toPineBar().wire()],
    if (fixture.feeds.isNotEmpty)
      'feeds': [for (final feed in fixture.feeds) feed.wire()],
  };
}

abstract interface class Preview34PineSession {
  Future<PineWorkspaceSnapshot> load();
  Future<void> save(PineWorkspaceSnapshot value);
  Future<List<PineWorkspaceLane>> evaluate(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  );
  Future<PineReplayPlaybackWorker> openReplay(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  );
  void invalidate();
  Future<void> close();
}

/// A single native lease owned by a chart/downloader. Dispose retires the
/// pending request and releases both the compressed spool and the page.
abstract interface class Preview34PublicHistoryWorker {
  Future<Map<String, Object?>> publicHistoryWindow(Map<String, Object?> scope);
  Future<void> dispose();
}

class NativePreview34PineSession implements Preview34PineSession {
  NativePreview34PineSession._(this._paths, this._service, this._store)
    : _manager = PineWorkspaceManager(_service);

  static Future<NativePreview34PineSession> start() async {
    final paths = await _platform.invokeMapMethod<String, String>('install');
    if (paths == null) throw StateError('Local runtime is unavailable');
    final worker = await PineRuntimeService.start(
      bridgePath: paths['bridge']!,
      pythonHome: paths['python']!,
      modulesPath: paths['modules']!,
      workerCount: 1,
      maxQueued: 2,
    );
    return NativePreview34PineSession._(
      paths,
      worker,
      PineWorkspaceStore(File("${paths['work']!}/editor.json")),
    );
  }

  /// Read the same atomically published editor snapshot as the chart, without
  /// creating an interpreter or taking the Replay lease.
  static Future<PineWorkspaceSnapshot> loadResearchScripts() async {
    if (!Platform.isAndroid) throw UnsupportedError('Android preview required');
    final paths = await _platform.invokeMapMethod<String, String>('install');
    final work = paths?['work'];
    if (work == null || !work.startsWith('/')) {
      throw StateError('Local workspace unavailable');
    }
    return PineWorkspaceStore(File("$work/editor.json")).load();
  }

  /// Allows Settings to open the local download tool without starting a
  /// strategy/workspace manager. The caller must await worker disposal.
  static Future<Preview34PublicHistoryWorker> startPublicHistory() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Public archive requires the Android preview');
    }
    final paths = await _platform.invokeMapMethod<String, String>('install');
    if (paths == null) throw StateError('Local public archive is unavailable');
    final worker = await PineEmbeddedReplay.start(
      bridgePath: paths['bridge']!,
      pythonHome: paths['python']!,
      modulesPath: paths['modules']!,
    );
    return _PreviewEmbeddedHistoryWorker(worker, () {});
  }

  Future<Preview34PublicHistoryWorker> openPublicHistory() {
    if (!Platform.isAndroid) {
      return Future.error(UnsupportedError('Public archive requires Android'));
    }
    return _acquireDeepWorker();
  }

  final Map<String, String> _paths;
  final PineRuntimeService _service;
  final PineWorkspaceStore _store;
  final PineWorkspaceManager _manager;
  Future<_PreviewEmbeddedHistoryWorker>? _deepLease;
  bool _closing = false;

  Future<_PreviewEmbeddedHistoryWorker> _acquireDeepWorker() {
    if (_closing || _deepLease != null) {
      return Future.error(StateError('Preview history worker already owned'));
    }
    late final Future<_PreviewEmbeddedHistoryWorker> pending;
    void release() {
      if (identical(_deepLease, pending)) _deepLease = null;
    }
    pending = _startReplayWorker().then(
      (worker) => _PreviewEmbeddedHistoryWorker(worker, release),
      onError: (Object error, StackTrace trace) {
        release();
        Error.throwWithStackTrace(error, trace);
      },
    );
    _deepLease = pending;
    return pending;
  }

  Future<void> _retireDeepWorker() async {
    final pending = _deepLease;
    if (pending != null) await (await pending).dispose();
  }

  static Future<PreviewFixture?> importLocal(
    PreviewPrivateStrategy strategy,
  ) async {
    final selected = await _platform.invokeMethod<String>('localFixture');
    if (selected == null) return null;
    try {
      return await Isolate.run(
        () => loadPreviewStrategyPickerCopy(File(selected), strategy),
      );
    } on PreviewStrategyReadFailure catch (error) {
      throw Preview34LoadError(error.verdict.message);
    }
  }

  @override
  Future<PineWorkspaceSnapshot> load() => _store.load();

  @override
  Future<void> save(PineWorkspaceSnapshot value) => _store.save(value);

  @override
  Future<List<PineWorkspaceLane>> evaluate(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  ) => _manager.evaluate(
    workspace: value,
    symbol: fixture.symbol,
    timeframe: fixture.timeframe,
    candles: fixture.previewCandles,
    feeds: fixture.previewFeeds,
    ownerCoverage: fixture.ownerCoverage,
  );

  @override
  Future<PineReplayPlaybackWorker> openReplay(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  ) => _open(fixture, value);

  Future<PineEmbeddedReplay> _open(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
  ) async {
    final Map<String, Object?> data;
    try {
      _validateReplayInput(fixture, value, includeSupplemental: true);
      data = await _replayInput(fixture);
    } on Object {
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.input);
    }
    final PineEmbeddedReplay worker;
    try {
      worker = await _startReplayWorker();
    } on Object {
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.workerStart);
    }
    try {
      await _openReplayWorker(worker, data, value);
      return worker;
    } on PineReplayPlaybackFailure {
      try { await worker.dispose(); } on Object { /* fail closed */ }
      rethrow;
    } on TimeoutException {
      try { await worker.dispose(); } on Object { /* fail closed */ }
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.deadline);
    } on Object {
      try { await worker.dispose(); } on Object { /* fail closed */ }
      throw const PineReplayPlaybackFailure(PineReplayFailureStage.workerOpen);
    }
  }

  void _validateReplayInput(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value, {
    bool includeSupplemental = false,
  }) {
    if (fixture.candles.isEmpty ||
        fixture.candles.length > pineEmbeddedMaxRows ||
        (!includeSupplemental && fixture.feeds.isNotEmpty) ||
        value.enabled.isEmpty) {
      throw StateError('Replay input outside verified preview scope');
    }
  }

  Future<Map<String, Object?>> _replayInput(PreviewFixture fixture) =>
      Isolate.run(() => preparePreview34ReplaySeries(fixture));

  Future<PreviewDeepDriver?> discoverDeepBacktest({
    required String spotSymbol,
    required int timeframeMs,
    required PineWorkspaceScript script,
    required PreviewDeepCancellation cancellation,
    required bool Function() current,
  }) async {
    // The Linux SDK worker intentionally has no implicit archive authority.
    if (!Platform.isAndroid || _closing) return null;
    return Preview34DeepBacktestDriver.discover(
      spotSymbol: spotSymbol,
      timeframeMs: timeframeMs,
      script: script,
      worker: _acquireDeepWorker,
      cancellation: cancellation,
      current: () => !_closing && current(),
    );
  }

  Future<PineEmbeddedReplay> _startReplayWorker() => PineEmbeddedReplay.start(
    bridgePath: _paths['bridge']!,
    pythonHome: _paths['python']!,
    modulesPath: _paths['modules']!,
  );

  Future<void> _openReplayWorker(
    PineEmbeddedReplay worker,
    Map<String, Object?> data,
    PineWorkspaceSnapshot value,
  ) async {
    final reply = await worker.open(
      series: data,
      scripts: [
        for (final script in value.enabled)
          {
            'key': script.id,
            'source': script.source,
            'inputs': script.inputs,
            'statement_budget': 10000,
          },
      ],
    );
    if (reply['ok'] != true) throw StateError('Local Replay rejected');
  }

  Future<PineEmbeddedIndexReport> preparePreviewIndex(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
    PreviewOperationMetrics metrics, {
    Future<void>? cancelled,
  }) async {
    _validateReplayInput(fixture, value);
    late final Map<String, Object?> data;
    return runPreviewReplayWorker<PineEmbeddedReplay, PineEmbeddedIndexReport>(
      acquire: (checkActive) async {
        data = await _replayInput(fixture);
        checkActive();
        return _startReplayWorker();
      },
      retire: (worker) => worker.dispose(),
      cancelled: cancelled,
      use: (worker, checkActive) async {
        await _openReplayWorker(worker, data, value);
        checkActive();
        final count = fixture.candles.length;
        final targets = pineEmbeddedIndexTargets(count);
        final built = await metrics.measure(
          'replay_index_build',
          () => worker.prepareIndex(targets),
        );
        checkActive();
        if (built['ok'] != true) throw StateError('Local index not ready');
        final audit = await metrics.measure(
          'replay_index_audit',
          worker.verifyIndex,
        );
        checkActive();
        return validatePineEmbeddedIndexReport(
          length: count,
          expected: targets.length,
          prepare: built,
          audit: audit,
        );
      },
    );
  }

  @override
  void invalidate() {
    _manager.invalidate();
    // Invalidating a device/chart scope must also abort an archive lease.
    // Keep the lease quarantined until ownership is actually released.
    unawaited(_retireDeepWorker().then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    ));
  }

  @override
  Future<void> close() async {
    _closing = true;
    _manager.close();
    try {
      await _retireDeepWorker();
    } finally {
      await _service.close();
    }
  }
}

final class _PreviewEmbeddedHistoryWorker
    implements PreviewDeepHistoryWorker, PreviewDeepHistoryControlledWorker, PreviewDeepHistoryProgressWorker, PreviewDeepHistoryPreflightWorker, PreviewDeepReplayWorker, PreviewDeepAdjacentReplayWorker, PreviewDeepCheckpointConfirmationWorker, PreviewDeepCheckpointReopenWorker, Preview34PublicHistoryWorker {
  _PreviewEmbeddedHistoryWorker(this._worker, this._afterRelease);
  final PineEmbeddedReplay _worker;
  final void Function() _afterRelease;
  Future<void>? _disposal;

  @override
  Future<Map<String, Object?>> publicHistoryWindow(
    Map<String, Object?> scope,
  ) => _worker.publicHistoryWindow(scope);

  @override
  Future<Map<String, Object?>> deepBacktestCoverage(Map<String, Object?> series) =>
      _worker.deepBacktestCoverage(series);

  @override
  Future<Map<String, Object?>> deepBacktestPreflight(
    Map<String, Object?> series,
    Map<String, Object?> selection,
  ) => _worker.deepBacktestPreflight(series, selection);

  @override
  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
  }) => _worker.deepBacktestRun(series, source: source, inputs: inputs);

  @override
  PreviewHostBacktestControl? startControlledBacktest(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required void Function(int) onProcessed,
  }) => startPreviewHostBacktest(
    _worker, scope, source: source, inputs: inputs, onProcessed: onProcessed,
  );

  @override
  Future<Map<String, Object?>> deepBacktestRunWithProgress(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required void Function(int) onProcessed,
  }) => _worker.deepBacktestRun(series, source: source, inputs: inputs,
    onProcessed: onProcessed);

  @override
  Future<Map<String, Object?>> deepReplayReopenCapability(
    Map<String, Object?> series, String archiveSha256,
  ) => _worker.deepReplayReopenCapability(series, archiveSha256);

  @override
  Future<Map<String, Object?>> deepReplayReopenLatest(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
  }) => _worker.deepReplayReopenLatest(
    series, source: source, inputs: inputs, archiveSha256: archiveSha256,
  );

  @override
  Future<Map<String, Object?>> deepReplayCheckpointCapability(
    Map<String, Object?> series, String archiveSha256,
  ) => _worker.deepReplayCheckpointCapability(series, archiveSha256);

  @override
  Future<Map<String, Object?>> deepReplayConfirmCheckpoint(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
    required String frameSha256,
  }) => _worker.deepReplayConfirmCheckpoint(
    series, source: source, inputs: inputs, archiveSha256: archiveSha256,
    frameSha256: frameSha256,
  );

  @override
  Future<Map<String, Object?>> deepReplayStep(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
    required String direction,
    required String archiveSha256,
  }) => _worker.deepReplayStep(
    series,
    source: source,
    inputs: inputs,
    persist: persist,
    direction: direction,
    archiveSha256: archiveSha256,
  );

  @override
  Future<Map<String, Object?>> deepReplaySeek(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
  }) => _worker.deepReplaySeek(series, source: source, inputs: inputs, persist: persist);

  @override
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    await _worker.dispose();
    _afterRelease();
  }
}
