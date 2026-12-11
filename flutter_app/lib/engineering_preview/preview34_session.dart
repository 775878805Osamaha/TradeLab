import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_embedded_replay.dart';
import '../pine_runtime/pine_models.dart';
import '../pine_runtime/pine_replay_playback.dart';
import '../pine_runtime/pine_runtime_service.dart';
import '../pine_runtime/pine_workspace.dart';
import 'main_preview33.dart' show PreviewFixture;
import 'preview_operation_metrics.dart';
import 'preview_strategy_intake.dart';

const preview34Timeframes = <String, int>{
  '1m': 1,
  '5m': 5,
  '15m': 15,
  '1h': 60,
};

class Preview34LoadError implements Exception {
  const Preview34LoadError(this.message);
  final String message;
}

const _platform = MethodChannel('tradelab.engineering33');

/// App-owned input boundary. A local file is never a provider price.
Future<PreviewFixture> preview34LoadMarket(
  TradeSymbol symbol,
  String interval,
  MarketApi api,
) async {
  final minutes = preview34Timeframes[interval];
  if (symbol.source != TradeSource.binance || minutes == null) {
    throw const MarketDataException('السوق غير متاح في المسار المعزول.');
  }
  final duration = 60000 * minutes;
  final rows = await api.binanceCandles(
    symbol: symbol.code,
    timeframe: interval,
    limit: 256,
    exactDurationMs: duration,
  );
  if (rows.isEmpty)
    throw const MarketDataException('لم تصل شموع Binance المغلقة.');
  final candles = List<PineChartCandle>.unmodifiable([
    for (final row in rows)
      PineChartCandle(row.candle, row.timestamp, row.timestamp + duration),
  ]);
  PineChartPrefix.freeze(candles);
  return PreviewFixture(
    'Binance · شموع مغلقة',
    'BINANCE:${symbol.code}',
    '$minutes',
    candles,
    const [],
    null,
  );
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

  final Map<String, String> _paths;
  final PineRuntimeService _service;
  final PineWorkspaceStore _store;
  final PineWorkspaceManager _manager;

  static Future<PreviewFixture?> importLocal(
    PreviewPrivateStrategy strategy,
  ) async {
    final selected = await _platform.invokeMethod<String>('localFixture');
    if (selected == null) return null;
    return Isolate.run(() async {
      final file = File(selected);
      try {
        final text = await file.readAsString();
        final verdict = inspectPreviewStrategyFixture(
          jsonDecode(text),
          strategy,
        );
        if (verdict != PreviewStrategyIntake.admittedForPreview) {
          throw Preview34LoadError(verdict.message);
        }
        return PreviewFixture.decode(text);
      } finally {
        await file.delete();
      }
    });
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
    if (fixture.candles.length > 4096 ||
        fixture.feeds.isNotEmpty ||
        value.enabled.isEmpty) {
      throw StateError('Replay input outside verified preview scope');
    }
    final data = await Isolate.run(
      () => <String, Object?>{
        'symbol': fixture.symbol,
        'timeframe': fixture.timeframe,
        'rows': [for (final row in fixture.candles) row.toPineBar().wire()],
      },
    );
    final worker = await PineEmbeddedReplay.start(
      bridgePath: _paths['bridge']!,
      pythonHome: _paths['python']!,
      modulesPath: _paths['modules']!,
    );
    try {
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
      return worker;
    } catch (_) {
      await worker.dispose();
      rethrow;
    }
  }

  Future<int> preparePreviewIndex(
    PreviewFixture fixture,
    PineWorkspaceSnapshot value,
    PreviewOperationMetrics metrics, {
    Future<void>? cancelled,
  }) async {
    final worker = await _open(fixture, value);
    var wasCancelled = false;
    unawaited(
      cancelled
              ?.then((_) async {
                wasCancelled = true;
                await worker.dispose();
              })
              .catchError((Object _, StackTrace __) {}) ??
          Future<void>.value(),
    );
    try {
      final count = fixture.candles.length;
      final built = await metrics.measure(
        'replay_index_build',
        () => worker.prepareIndex([
          for (int point = 256; point < count; point += 256) point,
          count,
        ]),
      );
      if (wasCancelled || built['ok'] != true)
        throw StateError('Local index not ready');
      final audit = await metrics.measure(
        'replay_index_audit',
        worker.verifyIndex,
      );
      final record = audit['index_audit'];
      if (wasCancelled ||
          audit['ok'] != true ||
          record is! Map ||
          record['rejected'] != 0 ||
          record['checked'] is! int ||
          (record['checked'] as int) <= 0) {
        throw StateError('Authenticated index verification failed');
      }
      return record['checked'] as int;
    } finally {
      await worker.dispose();
    }
  }

  @override
  void invalidate() => _manager.invalidate();

  @override
  Future<void> close() async {
    _manager.close();
    await _service.close();
  }
}
