import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/preview_host_backtest_control.dart';
import '../pine_runtime/pine_workspace.dart';
import '../pine_runtime/pine_strategy_report.dart' show PineMonthlyRisk;
import 'preview34_closed_candles.dart';
import 'preview34_deep_replay_driver.dart';
import 'preview_deep_backtest.dart';
import 'preview_replay_worker_lease.dart';

/// Local authority methods. Neither app requests nor this interface accept
/// market rows, archive locations, digests, or network credentials.
abstract interface class PreviewDeepHistoryWorker {
  Future<Map<String, Object?>> deepBacktestCoverage(
    Map<String, Object?> series,
  );
  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
  });
  Future<void> dispose();
}

/// Optional command. An ABI-1 worker may still have older Python dispatch.
abstract interface class PreviewDeepHistoryPreflightWorker {
  Future<Map<String, Object?>> deepBacktestPreflight(
    Map<String, Object?> series,
    Map<String, Object?> selection,
  );
}

abstract interface class PreviewDeepHistoryControlledWorker {
  PreviewHostBacktestControl? startControlledBacktest(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
    required void Function(int) onProcessed,
  });
}

abstract interface class PreviewDeepHistoryProgressWorker {
  Future<Map<String, Object?>> deepBacktestRunWithProgress(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required ValueChanged<int> onProcessed,
  });
}

abstract interface class PreviewDeepReplayWorker {
  Future<Map<String, Object?>> deepReplaySeek(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
  });
}

abstract interface class PreviewDeepCheckpointReopenWorker {
  Future<Map<String, Object?>> deepReplayReopenCapability(
    Map<String, Object?> series, String archiveSha256,
  );
  Future<Map<String, Object?>> deepReplayReopenLatest(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
  });
}

abstract interface class PreviewDeepCheckpointConfirmationWorker {
  Future<Map<String, Object?>> deepReplayCheckpointCapability(
    Map<String, Object?> series, String archiveSha256,
  );
  Future<Map<String, Object?>> deepReplayConfirmCheckpoint(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required String archiveSha256,
    required String frameSha256,
  });
}

abstract interface class PreviewDeepAdjacentReplayWorker {
  Future<Map<String, Object?>> deepReplayStep(
    Map<String, Object?> series, {
    required String source,
    required Map<String, Object?> inputs,
    required bool persist,
    required String direction,
    required String archiveSha256,
  });
}

bool _unsupportedAdjacentReply(Map<String, Object?> reply) {
  final error = reply['error'];
  return _exact(reply, {'version', 'ok', 'generation', 'cursor', 'error'}) &&
      reply['version'] is int &&
      reply['version'] == 1 &&
      reply['generation'] is int &&
      reply['generation'] == 0 &&
      reply['ok'] == false &&
      reply['cursor'] == null &&
      error is Map &&
      error.length == 2 &&
      error['type'] == 'ContractError' &&
      error['message'] == 'unknown Replay command';
}

typedef PreviewDeepWorkerFactory = Future<PreviewDeepHistoryWorker> Function();

final _hash = RegExp(r'^[0-9a-f]{64}$');
final _decimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]{1,4})?$');
const _maxMs = 253402300799999;
// Existing Pine transport budget. Mirror it to reject a wider worker claim.
const _nativeRows = 100000;
const _identity = {'provider', 'venue', 'symbol', 'timeframe_ms'};
const _ack = {'version', 'generation', 'ok', 'cursor', 'length', 'running'};

bool _exact(Map<String, Object?> object, Set<String> keys) =>
    object.length == keys.length && object.keys.every(keys.contains);

String _digest(Object? value) {
  if (value is! String || !_hash.hasMatch(value)) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  return value;
}

String _metric(Object? value, {bool nonNegative = false}) {
  if (value is! String ||
      value.length > 128 ||
      !_decimal.hasMatch(value) ||
      (nonNegative && value.startsWith('-'))) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  return value;
}

List<PreviewDeepEquityPoint> _equityCurve(
  Object? raw, {
  required int start,
  required int end,
  required int timeframe,
  required String finalEquity,
  required String maxDrawdown,
}) {
  if (raw is! List || raw.isEmpty || raw.length > 256) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  final points = <PreviewDeepEquityPoint>[];
  var previous = start - 1;
  final first = raw.first;
  final withDrawdown = first is Map && first.containsKey('drawdown');
  final lossLimit = withDrawdown ? double.tryParse(maxDrawdown) : null;
  if (withDrawdown && (lossLimit == null || !lossLimit.isFinite)) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  for (final point in raw) {
    if (point is! Map<String, Object?> ||
        !_exact(point, {'open_ms', 'equity', if (withDrawdown) 'drawdown'})) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    final time = point['open_ms'];
    final equity = _metric(point['equity']);
    final parsed = double.tryParse(equity);
    if (time is! int ||
        time < start ||
        time >= end ||
        time <= previous ||
        (time - start) % timeframe != 0 ||
        parsed == null ||
        !parsed.isFinite ||
        (time == end - timeframe && equity != finalEquity)) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    final loss = withDrawdown
        ? double.tryParse(_metric(point['drawdown'], nonNegative: true))
        : null;
    if (withDrawdown &&
        (loss == null || !loss.isFinite || loss > lossLimit!)) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    points.add((openMs: time, equity: parsed, drawdown: loss));
    previous = time;
  }
  if (points.first.openMs != start || points.last.openMs != end - timeframe) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  return List.unmodifiable(points);
}

/// Admit only the exact bounded suffix emitted by the historical worker.
List<PreviewDeepClosedTrade> decodePreviewDeepClosedTrades(Object? raw, {
  required int processed, required int totalClosed,
}) {
  if (raw is! List || raw.length != (totalClosed < 24 ? totalClosed : 24)) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  const fields = {'entry_bar', 'exit_bar', 'side', 'quantity',
    'entry_price', 'exit_price', 'net'};
  var lastExit = -1;
  final trades = <PreviewDeepClosedTrade>[];
  for (final row in raw) {
    if (row is! Map<String, Object?> || !_exact(row, fields)) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    final entry = row['entry_bar'], exit = row['exit_bar'], side = row['side'];
    if (entry is! int || exit is! int || entry < 0 || entry > exit ||
        exit < lastExit || exit >= processed || (side != 'long' && side != 'short')) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    String finite(String name, {bool positive = false}) {
      final text = _metric(row[name]);
      final value = double.tryParse(text);
      if (value == null || !value.isFinite || (positive && value <= 0)) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
      }
      return text;
    }
    trades.add((entryBar: entry, exitBar: exit, direction: side as String,
      quantity: finite('quantity', positive: true),
      entryPrice: finite('entry_price', positive: true),
      exitPrice: finite('exit_price', positive: true), net: finite('net')));
    lastExit = exit;
  }
  return List.unmodifiable(trades);
}

PineMonthlyRisk decodePreviewDeepMonthlyRisk(Object? raw, {
  required int start,
  required int end,
  required int timeframe,
}) {
  if (raw is! Map<String, Object?> ||
      !_exact(raw, {'months', 'start_ms', 'end_ms', 'sharpe', 'sortino'})) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  final n = raw['months'], first = raw['start_ms'], last = raw['end_ms'];
  if (n is! int || n < 2 || first is! int || last is! int ||
      first <= start || last > end || last <= first ||
      (first - start) % timeframe != 0 || (last - start) % timeframe != 0 ||
      first % Duration.millisecondsPerDay != 0 ||
      last % Duration.millisecondsPerDay != 0) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  final a = DateTime.fromMillisecondsSinceEpoch(first, isUtc: true);
  final b = DateTime.fromMillisecondsSinceEpoch(last, isUtc: true);
  if (a.day != 1 || b.day != 1 || 12 * (b.year - a.year) + b.month - a.month != n) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  double? score(String key) {
    final value = raw[key];
    if (value == null) return null;
    final parsed = double.tryParse(_metric(value));
    if (parsed == null || !parsed.isFinite) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    }
    return parsed;
  }

  return (count: n, firstUtcMs: first, endUtcMs: last,
      sharpe: score('sharpe'), sortino: score('sortino'));
}

Map<String, Object?> _payload(Map<String, Object?> reply, String field) {
  if (reply['version'] is! int ||
      reply['version'] != 1 ||
      reply['generation'] is! int ||
      reply['generation'] != 0) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  if (reply['ok'] == false) {
    final error = reply['error'];
    final type = error is Map ? error['type'] : null;
    final message = error is Map ? error['message'] : null;
    throw PreviewDeepFailure(switch ((type, message)) {
      ('BacktestCancelled', _) ||
      ('ReplayCancelled', _) =>
        PreviewDeepFailureKind.cancelled,
      ('HistoryError', _) ||
      (
        'ContractError',
        'trusted Android history is not mounted',
      ) =>
        PreviewDeepFailureKind.coverage,
      ('BacktestError', 'history exceeds the approved job bar budget') =>
        PreviewDeepFailureKind.budget,
      ('BacktestDeadline', 'history worker time budget exceeded') =>
        PreviewDeepFailureKind.deadline,
      _ => PreviewDeepFailureKind.engine,
    });
  }
  final payload = reply[field];
  if (!_exact(reply, {..._ack, field}) ||
      reply['ok'] != true ||
      reply['cursor'] != null ||
      reply['length'] != null ||
      reply['running'] != false ||
      payload is! Map<String, Object?>) {
    throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
  }
  return payload;
}

/// Offers work only for independently pinned Binance Spot history. This does
/// not expose a storage mount, manufacture archive authority or connect to an
/// exchange. The signed worker, not the visible chart, attests the archive.
final class Preview34DeepBacktestDriver
    implements PreviewDeepDriver, PreviewDeepArchiveReplaySource, PreviewDeepPreflightSource {
  Preview34DeepBacktestDriver._(
    this.coverage,
    this._scope,
    this._archiveSha,
    this._script,
    this._worker,
    this._current,
  );

  @override
  final PreviewDeepCoverage coverage;
  final Map<String, Object?> _scope;
  final String _archiveSha;
  final PineWorkspaceScript _script;
  final PreviewDeepWorkerFactory _worker;
  final bool Function() _current;
  bool _running = false;

  static Future<Preview34DeepBacktestDriver?> discover({
    required String spotSymbol,
    required int timeframeMs,
    required PineWorkspaceScript script,
    required PreviewDeepWorkerFactory worker,
    required PreviewDeepCancellation cancellation,
    required bool Function() current,
  }) async {
    if (script.kind != PineLaneKind.strategy ||
        !const {'BTCUSDT', 'ETHUSDT'}.contains(spotSymbol) ||
        timeframeMs <= 0 ||
        timeframeMs > 86400000 ||
        timeframeMs % 60000 != 0 ||
        !current() ||
        cancellation.requested) {
      return null;
    }
    final scope = Map<String, Object?>.unmodifiable({
      'provider': 'binance',
      'venue': 'spot',
      'symbol': spotSymbol,
      'timeframe_ms': timeframeMs,
    });
    try {
      final reply = await runPreviewReplayWorker(
        acquire: (_) => worker(),
        use: (w, checkActive) async {
          checkActive();
          return w.deepBacktestCoverage(scope);
        },
        retire: (w) => w.dispose(),
        cancelled: cancellation.signal,
      );
      if (!current() || cancellation.requested) return null;
      final measured = _payload(reply, 'coverage');
      if (!_exact(measured, {
            ..._identity,
            'first_open_ms',
            'end_ms',
            'rows',
            'max_run_bars',
            'archive_sha256',
          }) ||
          measured['timeframe_ms'] is! int ||
          scope.entries.any((e) => measured[e.key] != e.value)) {
        return null;
      }
      final first = measured['first_open_ms'];
      final end = measured['end_ms'];
      final rows = measured['rows'];
      final max = measured['max_run_bars'];
      if (first is! int ||
          end is! int ||
          rows is! int ||
          max is! int ||
          first < 0 ||
          end <= first ||
          end > _maxMs ||
          first % timeframeMs != 0 ||
          end % timeframeMs != 0 ||
          end > DateTime.now().millisecondsSinceEpoch ||
          max < 1 ||
          max > _nativeRows) {
        return null;
      }
      return Preview34DeepBacktestDriver._(
        PreviewDeepCoverage(
          symbol: 'BINANCE:$spotSymbol',
          timeframe: '${timeframeMs ~/ 60000} min',
          firstUtc: DateTime.fromMillisecondsSinceEpoch(first, isUtc: true),
          endUtc: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
          interval: Duration(milliseconds: timeframeMs),
          candles: rows,
          maxRunBars: max,
        ),
        scope,
        _digest(measured['archive_sha256']),
        script,
        worker,
        current,
      );
    } on Object {
      // An unavailable or rejected archive is not a demo price feed.
      return null;
    }
  }

  /// Read-only capability probe and window preflight. No run is authorized by
  /// this answer. Older workers, stale mounts or malformed replies return null.
  @override
  Future<PreviewDeepVerifiedPreflight?> preflight({
    required Object horizon,
    DateTime? customStart,
    DateTime? end,
    required PreviewDeepCancellation cancellation,
  }) async {
    const presets = <Object>{1, 2, 5, 10, '1m', '3m', '6m', 'all', 'custom'};
    if (_running ||
        !_current() ||
        cancellation.requested ||
        (horizon is! int && horizon is! String) ||
        !presets.contains(horizon) ||
        (horizon == 'custom') != (customStart != null) ||
        (customStart != null && (!customStart.isUtc || customStart.microsecond != 0)) ||
        (end != null && (!end.isUtc || end.microsecond != 0))) {
      return null;
    }
    final through = end ?? coverage.endUtc;
    final months = switch (horizon) {
      int years => years * 12,
      '1m' => 1,
      '3m' => 3,
      '6m' => 6,
      _ => 0,
    };
    final targetMonth = DateTime.utc(through.year, through.month - months);
    final monthLastDay = DateTime.utc(
      targetMonth.year, targetMonth.month + 1, 0,
    ).day;
    final expectedStart = customStart ??
        (horizon == 'all' ? coverage.firstUtc : DateTime.utc(
          targetMonth.year,
          targetMonth.month,
          through.day < monthLastDay ? through.day : monthLastDay,
          through.hour,
          through.minute,
          through.second,
          through.millisecond,
        ));
    final selection = Map<String, Object?>.unmodifiable({
      'horizon': horizon,
      if (customStart != null) 'start_ms': customStart.millisecondsSinceEpoch,
      if (end != null) 'end_ms': end.millisecondsSinceEpoch,
    });
    try {
      final reply = await runPreviewReplayWorker<
        PreviewDeepHistoryWorker, Map<String, Object?>?
      >(
        acquire: (_) => _worker(),
        use: (w, checkActive) async {
          checkActive();
          if (w is! PreviewDeepHistoryPreflightWorker) return null;
          return (w as PreviewDeepHistoryPreflightWorker)
              .deepBacktestPreflight(_scope, selection);
        },
        retire: (w) => w.dispose(),
        cancelled: cancellation.signal,
      );
      if (reply == null || _running || !_current() || cancellation.requested) {
        return null;
      }
      final payload = _payload(reply, 'preflight');
      if (!_exact(payload, {
            ..._identity,
            'horizon',
            'start_ms',
            'end_ms',
            'bars',
            'covered_bars',
            'uncovered_bars',
            'max_run_bars',
            'blocked_by',
            'archive_sha256',
          }) ||
          _scope.entries.any((e) => payload[e.key] != e.value) ||
          payload['timeframe_ms'] is! int ||
          payload['horizon']?.runtimeType != horizon.runtimeType ||
          payload['horizon'] != horizon ||
          _digest(payload['archive_sha256']) != _archiveSha) {
        return null;
      }
      final first = payload['start_ms'];
      final last = payload['end_ms'];
      final bars = payload['bars'];
      final covered = payload['covered_bars'];
      final missing = payload['uncovered_bars'];
      final max = payload['max_run_bars'];
      final blockers = payload['blocked_by'];
      final archiveFirst = coverage.firstUtc.millisecondsSinceEpoch;
      final archiveEnd = coverage.endUtc.millisecondsSinceEpoch;
      final frame = coverage.interval.inMilliseconds;
      if (first is! int ||
          last is! int ||
          bars is! int ||
          covered is! int ||
          missing is! int ||
          max is! int ||
          blockers is! List ||
          first < 0 ||
          first >= last ||
          last > archiveEnd ||
          last != (end?.millisecondsSinceEpoch ?? archiveEnd) ||
          first % frame != 0 ||
          last % frame != 0 ||
          first != expectedStart.millisecondsSinceEpoch ||
          bars != (last - first) ~/ frame ||
          covered != (last - (first < archiveFirst ? archiveFirst : first)) ~/ frame ||
          covered < 0 ||
          missing != bars - covered ||
          max != coverage.maxRunBars ||
          !listEquals(blockers, [
            if (bars > max) 'bar_budget',
            if (missing > 0) 'archive_coverage',
          ])) {
        return null;
      }
      return PreviewDeepVerifiedPreflight(
        start: DateTime.fromMillisecondsSinceEpoch(first, isUtc: true),
        end: DateTime.fromMillisecondsSinceEpoch(last, isUtc: true),
        candles: bars,
        coveredCandles: covered,
        exceedsBarBudget: bars > max,
      );
    } on Object {
      return null;
    }
  }

  @override
  Preview34DeepReplayDriver? createSealedReplay() {
    if (_running || !_current()) return null;
    final interval = preview34Timeframes.entries
        .where(
          (entry) => entry.value * 60000 == coverage.interval.inMilliseconds,
        )
        .firstOrNull
        ?.key;
    return interval == null
        ? null
        : _VerifiedArchiveReplayDriver(this, interval);
  }

  @override
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  }) async {
    if (_running) throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    if (cancellation.requested || !_current()) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
    }
    final count = coverage.barsIn(window);
    if (count == null ||
        window.start.microsecond != 0 ||
        window.end.microsecond != 0) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    if (count > coverage.maxRunBars) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.budget);
    }
    final scope = Map<String, Object?>.unmodifiable({
      ..._scope,
      'start_ms': window.start.millisecondsSinceEpoch,
      'end_ms': window.end.millisecondsSinceEpoch,
    });
    _running = true;
    var progressFault = false;
    try {
      final reply = await runPreviewReplayWorker(
        acquire: (_) => _worker(),
        use: (w, checkActive) async {
          checkActive();
          var acceptingProgress = true;
          var lastProgress = 0;
          PreviewHostBacktestControl? control;
          void report(int value) {
            if (!acceptingProgress || progressFault || !_current() ||
                cancellation.requested) return;
            if (value <= 0 || value >= count || value % 256 != 0 ||
                value < lastProgress) {
              // A worker may deliver its terminal receipt even after its
              // progress stream failed. Never publish that receipt.
              progressFault = true;
              return;
            }
            if (value == lastProgress) return;
            lastProgress = value;
            onProcessed(value);
          }
          try {
            if (w is PreviewDeepHistoryControlledWorker) {
              control = (w as PreviewDeepHistoryControlledWorker).startControlledBacktest(
                scope, source: _script.source, inputs: _script.inputs, onProcessed: report,
              );
              if (control != null) {
                cancellation.bindPause(control);
                return await control.result;
              }
            }
            if (w is PreviewDeepHistoryProgressWorker) {
              return await (w as PreviewDeepHistoryProgressWorker).deepBacktestRunWithProgress(
                scope, source: _script.source, inputs: _script.inputs, onProcessed: report,
              );
            }
            return await w.deepBacktestRun(scope, source: _script.source, inputs: _script.inputs);
          } finally {
            acceptingProgress = false;
            if (control != null) cancellation.unbindPause(control);
          }
        },
        retire: (w) => w.dispose(),
        cancelled: cancellation.signal,
      );
      if (cancellation.requested || !_current()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
      }
      if (progressFault) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
      }
      final result = _payload(reply, 'receipt');
      if (!_exact(result, {
            ...scope.keys,
            'processed',
            'sha256',
            'source_sha256',
            'input_sha256',
            'market_sha256',
            'archive_sha256',
            'fills',
            'closed_trades',
            'final_equity',
            'final_net_profit',
            'final_open_profit',
            'max_drawdown',
            if (result.containsKey('equity_curve')) 'equity_curve',
            if (result.containsKey('monthly_risk')) 'monthly_risk',
            if (result.containsKey('recent_closed')) 'recent_closed',
          }) ||
          result['timeframe_ms'] is! int ||
          result['start_ms'] is! int ||
          result['end_ms'] is! int ||
          scope.entries.any((e) => result[e.key] != e.value) ||
          result['processed'] is! int ||
          result['processed'] != count ||
          _digest(result['archive_sha256']) != _archiveSha ||
          _digest(result['source_sha256']) !=
              sha256.convert(utf8.encode(_script.source)).toString()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
      }
      final fills = result['fills'];
      final closed = result['closed_trades'];
      if (fills is! int || fills < 0 || closed is! int || closed < 0) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
      }
      // The input and market digests are the authenticated worker's facts;
      // schema validation does not independently rehash market rows in Dart.
      _digest(result['input_sha256']);
      final marketSha = _digest(result['market_sha256']);
      final equity = _metric(result['final_equity']);
      final maxDrawdown = _metric(result['max_drawdown'], nonNegative: true);
      final receipt = PreviewDeepReceipt(
        window: window,
        processed: count,
        sha256: _digest(result['sha256']),
        marketProvenance: PreviewDeepMarketProvenance(
          archiveSha256: _archiveSha,
          marketSha256: marketSha,
        ),
        broker: PreviewDeepBrokerSummary(
          fills: fills,
          closedTrades: closed,
          recentClosed: result.containsKey('recent_closed')
              ? decodePreviewDeepClosedTrades(result['recent_closed'],
                  processed: count, totalClosed: closed)
              : null,
          equity: equity,
          equityCurve: result.containsKey('equity_curve')
              ? _equityCurve(
                  result['equity_curve'],
                  start: window.start.millisecondsSinceEpoch,
                  end: window.end.millisecondsSinceEpoch,
                  timeframe: coverage.interval.inMilliseconds,
                  finalEquity: equity,
                  maxDrawdown: maxDrawdown,
                )
              : const [],
          monthlyRisk: result.containsKey('monthly_risk')
              ? decodePreviewDeepMonthlyRisk(
                  result['monthly_risk'],
                  start: window.start.millisecondsSinceEpoch,
                  end: window.end.millisecondsSinceEpoch,
                  timeframe: coverage.interval.inMilliseconds,
                )
              : null,
          netProfit: _metric(result['final_net_profit']),
          openProfit: _metric(result['final_open_profit']),
          maxDrawdown: maxDrawdown,
        ),
      );
      // The final count is emitted only from a verified receipt, never telemetry.
      onProcessed(count);
      if (cancellation.requested || !_current()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
      }
      return receipt;
    } on Object catch (error) {
      if (cancellation.requested || !_current()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
      }
      if (error is PreviewDeepFailure) rethrow;
      throw PreviewDeepFailure(error is TimeoutException
          ? PreviewDeepFailureKind.deadline
          : PreviewDeepFailureKind.engine);
    } finally {
      _running = false;
    }
  }
}

/// Opt-in view over the already admitted archive, not a new mount or a
/// strategy evaluated from the chart's limited price window.
final class _VerifiedArchiveReplayDriver
    implements
        Preview34VerifiedStrategyReplayDriver,
        Preview34AdjacentStrategyReplayDriver,
        Preview34CheckpointConfirmationDriver,
        Preview34CheckpointReopenDriver,
        Preview34CheckpointComparisonDriver,
        Preview34BoundedDeepReplayDriver {
  _VerifiedArchiveReplayDriver(this._owner, this.interval);
  final Preview34DeepBacktestDriver _owner;
  @override
  final String interval;
  PreviewDeepCancellation? _request;
  bool _closed = false;
  @override
  ({int cursor, int? anchor, bool checkpointSaved, String equity})? outcome;
  @override
  String get strategyTitle => _owner._script.title;
  @override
  String get seriesIdentity => '${_owner.coverage.symbol} · $interval';
  @override
  int get durationMs => _owner.coverage.interval.inMilliseconds;
  @override
  int get firstOpenUtcMs => _owner.coverage.firstUtc.millisecondsSinceEpoch;
  @override
  int get sealedThroughMs {
    final approved = _owner.coverage.firstUtc.millisecondsSinceEpoch +
        _owner.coverage.maxRunBars * durationMs;
    final end = _owner.coverage.endUtc.millisecondsSinceEpoch;
    return approved < end ? approved : end;
  }

  @override
  Future<List<PineChartCandle>> read(int closeUtcMs) =>
      readVerified(closeUtcMs, persist: false);

  int? _lastVerifiedClose;
  String? _lastVerifiedFrame;
  String? _lastVerifiedEquity;
  bool? _confirmationSupported;
  bool? _reopenSupported;

  @override
  bool get canReopenCheckpoint => !_closed && _owner._current() &&
      _reopenSupported == true && _lastVerifiedClose != null;

  @override
  bool get canCompareCheckpoint => canReopenCheckpoint &&
      _lastVerifiedEquity != null && _lastVerifiedClose! - durationMs > firstOpenUtcMs;

  @override
  Future<Preview34ReplayEquityComparison> compareCheckpoint(int displayedCloseUtcMs) async {
    if (!canCompareCheckpoint || displayedCloseUtcMs != _lastVerifiedClose) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    final displayed = (closeUtcMs: displayedCloseUtcMs, equity: _lastVerifiedEquity!);
    late Preview34ReplayEquityPoint checkpoint;
    await _readVerified(
      displayedCloseUtcMs - durationMs, persist: false, reopening: true,
      readOnlyComparison: (point) => checkpoint = point,
    );
    return (checkpoint: checkpoint, displayed: displayed);
  }

  @override
  Future<List<PineChartCandle>> reopenLatestCheckpoint(int ceilingCloseUtcMs) async {
    if (!canReopenCheckpoint || ceilingCloseUtcMs > _lastVerifiedClose!) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    return _readVerified(ceilingCloseUtcMs, persist: false, reopening: true);
  }
  @override
  bool get canConfirmCheckpoint =>
      !_closed && _owner._current() && _confirmationSupported == true &&
      _lastVerifiedFrame != null;

  bool _supportsCheckpointCapability(Map<String, Object?> reply, String field) {
    try {
      final claim = _payload(reply, field);
      return _exact(claim, {..._identity, 'archive_sha256', 'schema'}) &&
          claim['schema'] is int && claim['schema'] == 1 && claim['timeframe_ms'] is int &&
          _owner._scope.entries.every((entry) => claim[entry.key] == entry.value) &&
          _digest(claim['archive_sha256']) == _owner._archiveSha;
    } on Object {
      return false;
    }
  }
  bool _adjacentUnsupported = false;

  @override
  Future<List<PineChartCandle>> stepVerified(
    int currentCloseUtcMs, {
    required bool forward,
  }) async {
    if (currentCloseUtcMs != _lastVerifiedClose) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    return _readVerified(
      currentCloseUtcMs + (forward ? durationMs : -durationMs),
      persist: false,
      adjacentFrom: currentCloseUtcMs,
    );
  }

  @override
  Future<List<PineChartCandle>> readVerified(int closeUtcMs, {required bool persist}) =>
      _readVerified(closeUtcMs, persist: persist);

  Future<List<PineChartCandle>> _readVerified(
    int closeUtcMs, {
    required bool persist,
    int? adjacentFrom,
    bool reopening = false,
    void Function(Preview34ReplayEquityPoint)? readOnlyComparison,
  }) async {
    final first = _owner.coverage.firstUtc.millisecondsSinceEpoch;
    var cursor = (closeUtcMs - first) ~/ durationMs;
    if (_closed ||
        !_owner._current() ||
        _request != null ||
        closeUtcMs <= first ||
        closeUtcMs > sealedThroughMs ||
        closeUtcMs % durationMs != 0 ||
        cursor <= 0) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    final expectedFrame = persist ? _lastVerifiedFrame : null;
    if (persist && (!canConfirmCheckpoint || closeUtcMs != _lastVerifiedClose)) {
      throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
    }
    var support = _confirmationSupported;
    var reopenSupport = _reopenSupported;
    if (readOnlyComparison == null) outcome = null;
    final cancellation = _request = PreviewDeepCancellation();
    var scope = {..._owner._scope, 'close_ms': closeUtcMs};
    try {
      final reply = await runPreviewReplayWorker(
        acquire: (_) => _owner._worker(),
        use: (worker, checkActive) async {
          checkActive();
          if (worker is! PreviewDeepReplayWorker) {
            throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
          }
          final confirmation = worker is PreviewDeepCheckpointConfirmationWorker
              ? worker as PreviewDeepCheckpointConfirmationWorker : null;
          final reopeningWorker = worker is PreviewDeepCheckpointReopenWorker
              ? worker as PreviewDeepCheckpointReopenWorker : null;
          if (reopening) {
            if (reopeningWorker == null) {
              throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
            }
            return reopeningWorker.deepReplayReopenLatest(
              scope, source: _owner._script.source, inputs: _owner._script.inputs,
              archiveSha256: _owner._archiveSha,
            );
          }
          if (persist) {
            if (confirmation == null || expectedFrame == null) {
              throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
            }
            return confirmation.deepReplayConfirmCheckpoint(
              scope, source: _owner._script.source, inputs: _owner._script.inputs,
              archiveSha256: _owner._archiveSha, frameSha256: expectedFrame,
            );
          }
          if (support == null) {
            support = confirmation != null && _supportsCheckpointCapability(
              await confirmation.deepReplayCheckpointCapability(_owner._scope, _owner._archiveSha),
              'checkpoint_confirmation');
            checkActive();
          }
          if (reopenSupport == null) {
            reopenSupport = reopeningWorker != null && _supportsCheckpointCapability(
              await reopeningWorker.deepReplayReopenCapability(_owner._scope, _owner._archiveSha),
              'checkpoint_reopen');
            checkActive();
          }
          if (adjacentFrom != null &&
              !_adjacentUnsupported &&
              worker is PreviewDeepAdjacentReplayWorker) {
            final adjacent = await (worker as PreviewDeepAdjacentReplayWorker)
                .deepReplayStep(
              {...scope, 'close_ms': adjacentFrom},
              source: _owner._script.source,
              inputs: _owner._script.inputs,
              persist: false,
              direction: closeUtcMs > adjacentFrom ? 'forward' : 'backward',
              archiveSha256: _owner._archiveSha,
            );
            checkActive();
            if (!_unsupportedAdjacentReply(adjacent)) return adjacent;
            _adjacentUnsupported = true;
          }
          return (worker as PreviewDeepReplayWorker).deepReplaySeek(
            scope,
            source: _owner._script.source,
            inputs: _owner._script.inputs,
            persist: persist,
          );
        },
        retire: (worker) => worker.dispose(),
        cancelled: cancellation.signal,
      );
      if (_closed || cancellation.requested || !_owner._current()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
      }
      final frame = _payload(reply, 'sealed_frame');
      if (reopening) {
        final actualClose = frame['close_ms'];
        if (actualClose is! int || actualClose <= first || actualClose > closeUtcMs ||
            actualClose % durationMs != 0) {
          throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
        }
        closeUtcMs = actualClose;
        // The request still attests the shown ceiling; validate the reply separately.
        scope = {...scope, 'close_ms': actualClose};
        cursor = (actualClose - first) ~/ durationMs;
        if (frame['checkpoint_cursor'] != cursor || frame['processed'] != 0 ||
            frame['checkpoint_saved'] != true) {
          throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
        }
      }
      final frameSha = _digest(frame['frame_sha256']);
      if (expectedFrame != null && frameSha != expectedFrame) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.coverage);
      }
      final anchor = frame['checkpoint_cursor'];
      final saved = frame['checkpoint_saved'];
      final tick = frame['tick'];
      final step = frame['strategy_step'];
      final values = frame['rows'];
      if (!_exact(frame, {
            ...scope.keys,
            'cursor',
            'archive_sha256',
            'source_sha256',
            'rows',
            'tick',
            'strategy_step',
            'frame_sha256',
            'checkpoint_cursor',
            'checkpoint_saved',
            'processed',
          }) ||
          scope.entries.any((entry) => frame[entry.key] != entry.value) ||
          frame['cursor'] != cursor ||
          frame['cursor'] is! int ||
          (anchor != null &&
              (anchor is! int || anchor <= 0 || anchor > cursor)) ||
          saved is! bool ||
          frame['processed'] != cursor - (anchor as int? ?? 0) ||
          _digest(frame['archive_sha256']) != _owner._archiveSha ||
          _digest(frame['source_sha256']) !=
              sha256.convert(utf8.encode(_owner._script.source)).toString() ||
          tick is! Map ||
          tick['confirmed'] != true ||
          tick['bar_index'] != cursor - 1 ||
          step is! Map ||
          step['time'] != closeUtcMs - durationMs ||
          step['time_close'] != closeUtcMs ||
          values is! List ||
          values.length !=
              (cursor < preview34DeepReplayRows
                  ? cursor
                  : preview34DeepReplayRows)) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
      }
      final book = step['post_fill'];
      final equity = _metric(book is Map ? book['equity'] : null);
      final bars = <PineChartCandle>[];
      for (final raw in values) {
        if (raw is! List ||
            raw.length != 7 ||
            raw[0] is! int ||
            raw[1] is! int) {
          throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
        }
        double price(int index) =>
            double.parse(_metric(raw[index], nonNegative: true));
        bars.add(
          PineChartCandle(
            TradeCandle(
              price(2),
              price(3),
              price(4),
              price(5),
              sourceVolume: price(6),
            ),
            raw[0] as int,
            raw[1] as int,
          ),
        );
      }
      final verified = verifyPreview34DeepReplayPage(
        bars,
        closeUtcMs: closeUtcMs,
        durationMs: durationMs,
        sealedThroughMs: sealedThroughMs,
      );
      if (readOnlyComparison != null) {
        readOnlyComparison((closeUtcMs: closeUtcMs, equity: equity));
        return verified;
      }
      outcome = (
        cursor: cursor,
        anchor: anchor,
        checkpointSaved: saved,
        equity: equity,
      );
      _confirmationSupported = support;
      _reopenSupported = reopenSupport;
      _lastVerifiedFrame = frameSha;
      _lastVerifiedEquity = equity;
      _lastVerifiedClose = closeUtcMs;
      return verified;
    } finally {
      if (identical(_request, cancellation)) _request = null;
    }
  }

  @override
  void cancel() {
    _request?.cancel();
    outcome = null;
  }

  @override
  void close() {
    _closed = true;
    cancel();
  }
}
