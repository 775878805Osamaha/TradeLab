import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../pine_runtime/pine_workspace.dart';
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
      ('ReplayCancelled', _) => PreviewDeepFailureKind.cancelled,
      ('HistoryError', _) ||
      (
        'ContractError',
        'trusted Android history is not mounted',
      ) => PreviewDeepFailureKind.coverage,
      ('BacktestError', 'history exceeds the approved job bar budget') =>
        PreviewDeepFailureKind.budget,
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
final class Preview34DeepBacktestDriver implements PreviewDeepDriver {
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
    try {
      final reply = await runPreviewReplayWorker(
        acquire: (_) => _worker(),
        use: (w, checkActive) async {
          checkActive();
          return w.deepBacktestRun(
            scope,
            source: _script.source,
            inputs: _script.inputs,
          );
        },
        retire: (w) => w.dispose(),
        cancelled: cancellation.signal,
      );
      if (cancellation.requested || !_current()) {
        throw const PreviewDeepFailure(PreviewDeepFailureKind.cancelled);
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
      _digest(result['market_sha256']);
      final receipt = PreviewDeepReceipt(
        window: window,
        processed: count,
        sha256: _digest(result['sha256']),
        broker: PreviewDeepBrokerSummary(
          fills: fills,
          closedTrades: closed,
          equity: _metric(result['final_equity']),
          netProfit: _metric(result['final_net_profit']),
          openProfit: _metric(result['final_open_profit']),
          maxDrawdown: _metric(result['max_drawdown'], nonNegative: true),
        ),
      );
      // Only confirmed terminal progress. Native wire does not give partial
      // execution acknowledgements for this operation.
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
      throw const PreviewDeepFailure(PreviewDeepFailureKind.engine);
    } finally {
      _running = false;
    }
  }
}
