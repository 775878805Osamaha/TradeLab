import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../pine_runtime/pine_workspace.dart';
import '../pine_runtime/pine_strategy_report.dart' show PineMonthlyRisk;
import 'preview34_deep_backtest_driver.dart' show decodePreviewDeepMonthlyRisk, decodePreviewDeepClosedTrades;
import 'preview34_quant_launcher.dart' show PreviewQuantResearchScope;
import 'preview_deep_backtest.dart';

final class QuantNativeReportCapacity implements Exception {
  const QuantNativeReportCapacity();
}

/// A retained receipt resolved against a current exact script scope.
final class QuantNativeSavedRun {
  const QuantNativeSavedRun._({
    required this.strategyTitle,
    required this.symbol,
    required this.interval,
    required this.receipt,
  });

  final String strategyTitle, symbol, interval;
  final PreviewDeepReceipt receipt;
}

/// Bounded owner-local reports from signed archive runs. Import has no
/// access. Each scope keeps its latest result; unrelated completed results
/// are never silently evicted and the original storage byte cap is unchanged.
final class QuantNativeReportStore {
  QuantNativeReportStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const storageKey = 'tradelab-quant-native-archive-report-v1';
  static const _maxWire = 49152;
  static const maxScopes = 4;
  static const _maxUtcMs = 253402300799999;
  static const _maxBars = 100000;
  static const _maxPoints = 256;
  static final _sha = RegExp(r'^[0-9a-f]{64}$');
  static final _symbol = RegExp(r'^[A-Z0-9][A-Z0-9._-]{1,31}$');
  static final _metric = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]{1,4})?$');
  static Future<void> _writes = Future<void>.value();
  final FlutterSecureStorage _storage;

  static String _digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  static String _scope(String symbol, int frame, PineWorkspaceScript script) {
    if (!_symbol.hasMatch(symbol) || frame < 1 || frame > 864000000 ||
        script.kind != PineLaneKind.strategy) {
      throw const FormatException('Native research scope');
    }
    return _scopedDigest(symbol, frame, _scriptScope(script));
  }

  // Keep the original scope wire byte-for-byte, hashing the source once
  // per script when resolving the bounded cross-product.
  static List<Object> _scriptScope(PineWorkspaceScript script) {
    final keys = script.inputs.keys.toList()..sort();
    return [
      script.id, _digest(script.source),
      for (final key in keys) [key, script.inputs[key]],
    ];
  }

  static String _scopedDigest(String symbol, int frame, List<Object> script) =>
      _digest([symbol, frame, ...script]);

  static bool _keys(Map row, Set<String> fields) =>
      row.length == fields.length && fields.every(row.containsKey);

  static String _hash(Object? raw) {
    if (raw is! String || !_sha.hasMatch(raw)) {
      throw const FormatException('Native research fingerprint');
    }
    return raw;
  }

  static int _uint(Object? raw, {int maximum = _maxUtcMs}) {
    if (raw is! int || raw < 0 || raw > maximum) {
      throw const FormatException('Native research integer');
    }
    return raw;
  }

  static double _number(Object? raw) {
    if (raw is! num || !raw.toDouble().isFinite) {
      throw const FormatException('Native research point');
    }
    return raw.toDouble();
  }

  static String _decimal(Object? raw, {bool nonnegative = false}) {
    if (raw is! String || raw.length > 128 || !_metric.hasMatch(raw) ||
        !(double.tryParse(raw)?.isFinite ?? false) ||
        (nonnegative && raw.startsWith('-'))) {
      throw const FormatException('Native research metric');
    }
    return raw;
  }

  static Iterable<Map> _open(String? raw) {
    if (raw == null) return const [];
    if (raw.length > _maxWire) {
      throw const FormatException('Native research storage size');
    }
    final envelope = jsonDecode(raw);
    if (envelope is! Map || !_keys(envelope, {'body', 'sha256'}) ||
        envelope['body'] is! String ||
        sha256.convert(utf8.encode(envelope['body'] as String)).toString() !=
            _hash(envelope['sha256'])) {
      throw const FormatException('Native research storage checksum');
    }
    final body = jsonDecode(envelope['body'] as String);
    if (body is! Map || body['version'] is! int) {
      throw const FormatException('Native research storage schema');
    }
    if (body['version'] == 1) return [body]; // Preserve pre-index reports.
    final rows = body['reports'];
    if (body['version'] != 2 || !_keys(body, {'version', 'reports'}) ||
        rows is! List || rows.isEmpty || rows.length > maxScopes ||
        rows.any((row) => row is! Map)) {
      throw const FormatException('Native research report index');
    }
    return List<Map>.from(rows);
  }

  static String _wrap(Map body) {
    final encoded = jsonEncode(body);
    return jsonEncode({
      'body': encoded,
      'sha256': sha256.convert(utf8.encode(encoded)).toString(),
    });
  }

  static ({String scope, int frame, PreviewDeepReceipt receipt}) _decode(
      Map body) {
    final version = body['version'];
    final hasRisk = body.containsKey('monthly_risk');
    final hasClosed = body.containsKey('recent_closed');
    if (version is! int || version != (hasRisk || hasClosed ? 2 : 1) ||
        !_keys(body, {
      if (hasRisk) 'monthly_risk',
      if (hasClosed) 'recent_closed',
      'version', 'scope', 'frame', 'start', 'end', 'bars', 'receipt',
      'archive', 'market', 'fills', 'closed', 'equity', 'net', 'open',
      'drawdown', 'points',
    })) {
      throw const FormatException('Native research storage schema');
    }
    final scope = _hash(body['scope']);
    final frame = _uint(body['frame'], maximum: 864000000);
    final start = _uint(body['start']);
    final end = _uint(body['end']);
    final bars = _uint(body['bars'], maximum: _maxBars);
    if (frame == 0 || bars == 0 || end <= start ||
        start % frame != 0 || end - start != frame * bars) {
      throw const FormatException('Native research window');
    }
    final points = body['points'];
    if (points is! List || points.length > _maxPoints ||
        points.length > bars) {
      throw const FormatException('Native research curve');
    }
    final equity = _decimal(body['equity']);
    final maxDrawdown = _decimal(body['drawdown'], nonnegative: true);
    final curve = <PreviewDeepEquityPoint>[];
    var previous = start - frame;
    for (final point in points) {
      if (point is! List || point.length != 3) {
        throw const FormatException('Native research point shape');
      }
      final time = _uint(point[0]);
      final value = _number(point[1]);
      final drawdown = point[2] == null ? null : _number(point[2]);
      if (time <= previous || time < start || time >= end ||
          (time - start) % frame != 0 ||
          (drawdown != null &&
              (drawdown < 0 || drawdown > double.parse(maxDrawdown)))) {
        throw const FormatException('Native research point range');
      }
      curve.add((openMs: time, equity: value, drawdown: drawdown));
      previous = time;
    }
    if (curve.isNotEmpty &&
        (curve.first.openMs != start || curve.last.openMs != end - frame ||
            curve.last.equity != double.parse(equity))) {
      throw const FormatException('Native research curve endpoint');
    }
    final totalClosed = _uint(body['closed']);
    PineMonthlyRisk? risk;
    List<PreviewDeepClosedTrade>? recent;
    if (hasRisk || hasClosed) {
      try {
        if (hasRisk) {
          risk = decodePreviewDeepMonthlyRisk(body['monthly_risk'],
            start: start, end: end, timeframe: frame);
        }
        if (hasClosed) {
          recent = decodePreviewDeepClosedTrades(body['recent_closed'],
            processed: bars, totalClosed: totalClosed);
        }
      } on PreviewDeepFailure {
        throw const FormatException('Native research result details');
      }
    }
    return (
      scope: scope,
      frame: frame,
      receipt: PreviewDeepReceipt(
        window: (
          start: DateTime.fromMillisecondsSinceEpoch(start, isUtc: true),
          end: DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
        ),
        processed: bars,
        sha256: _hash(body['receipt']),
        marketProvenance: PreviewDeepMarketProvenance(
          archiveSha256: _hash(body['archive']),
          marketSha256: _hash(body['market']),
        ),
        broker: PreviewDeepBrokerSummary(
          fills: _uint(body['fills']),
          closedTrades: totalClosed,
          recentClosed: recent,
          equity: equity,
          netProfit: _decimal(body['net']),
          openProfit: _decimal(body['open']),
          maxDrawdown: maxDrawdown,
          equityCurve: List.unmodifiable(curve),
          monthlyRisk: risk,
        ),
      ),
    );
  }

  Future<void> save({
    required String symbol,
    required int timeframeMs,
    required PineWorkspaceScript script,
    required PreviewDeepReceipt receipt,
    bool Function()? current,
  }) async {
    final scope = _scope(symbol, timeframeMs, script);
    final broker = receipt.broker;
    final provenance = receipt.marketProvenance;
    if (broker == null || provenance == null ||
        !receipt.window.start.isUtc || !receipt.window.end.isUtc ||
        receipt.window.start.microsecond != 0 ||
        receipt.window.end.microsecond != 0 ||
        broker.equityCurve.length > _maxPoints) {
      throw const FormatException('Native research receipt required');
    }
    final risk = broker.monthlyRisk;
    final body = <String, Object?>{
      'version': risk == null && broker.recentClosed == null ? 1 : 2,
      if (broker.recentClosed case final recent?) 'recent_closed': [
        for (final trade in recent) {
          'entry_bar': trade.entryBar, 'exit_bar': trade.exitBar,
          'side': trade.direction, 'quantity': trade.quantity,
          'entry_price': trade.entryPrice, 'exit_price': trade.exitPrice, 'net': trade.net,
        },
      ],
      if (risk != null) 'monthly_risk': {
        'months': risk.count, 'start_ms': risk.firstUtcMs, 'end_ms': risk.endUtcMs,
        'sharpe': risk.sharpe?.toString(), 'sortino': risk.sortino?.toString(),
      },
      'scope': scope, 'frame': timeframeMs,
      'start': receipt.window.start.millisecondsSinceEpoch,
      'end': receipt.window.end.millisecondsSinceEpoch,
      'bars': receipt.processed, 'receipt': receipt.sha256,
      'archive': provenance.archiveSha256, 'market': provenance.marketSha256,
      'fills': broker.fills, 'closed': broker.closedTrades,
      'equity': broker.equity, 'net': broker.netProfit,
      'open': broker.openProfit, 'drawdown': broker.maxDrawdown,
      'points': [for (final point in broker.equityCurve)
        [point.openMs, point.equity, point.drawdown]],
    };
    _decode(body);
    final pending = _writes.then((_) async {
      if (current?.call() == false) {
        throw StateError('Native research write scope retired');
      }
      final prior = await _storage.read(key: storageKey);
      final reports = <String, Map>{};
      for (final row in _open(prior)) {
        final existing = _decode(row);
        if (reports.containsKey(existing.scope)) {
          throw const FormatException('Duplicate native research scope');
        }
        reports[existing.scope] = row;
      }
      reports[scope] = body;
      // The local checksum detects damaged storage. The signed worker is
      // the authority for the original receipt, not this checksum.
      final raw = _wrap({'version': 2, 'reports': reports.values.toList()});
      if (reports.length > maxScopes || raw.length > _maxWire) {
        throw const QuantNativeReportCapacity();
      }
      if (current?.call() == false) {
        throw StateError('Native research write scope retired');
      }
      await _storage.write(key: storageKey, value: raw);
    });
    // Unsuccessful writing must not poison storage for later executions.
    _writes = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    await pending;
  }

  /// Reads one secure-store snapshot without a write, migration or runtime
  /// call. Orphaned scope hashes are neither guessed nor removed.
  Future<List<QuantNativeSavedRun>> listForWorkspace(
    List<PineWorkspaceScript> scripts,
  ) async {
    if (scripts.length > PineWorkspaceSnapshot.maxScripts ||
        scripts.map((script) => script.id).toSet().length != scripts.length) {
      throw const FormatException('Native research workspace scope');
    }
    final strategies = <({String title, List<Object> scope})>[
      for (final script in scripts)
        if (script.kind == PineLaneKind.strategy)
          (title: script.title, scope: _scriptScope(script)),
    ];
    await _writes;
    final raw = await _storage.read(key: storageKey);
    final retained = <String, ({int frame, PreviewDeepReceipt receipt})>{};
    for (final row in _open(raw)) {
      final saved = _decode(row);
      if (retained.containsKey(saved.scope)) {
        throw const FormatException('Duplicate native research scope');
      }
      retained[saved.scope] = (frame: saved.frame, receipt: saved.receipt);
    }
    if (retained.isEmpty || strategies.isEmpty) return const [];

    final runs = <QuantNativeSavedRun>[];
    for (final strategy in strategies) {
      for (final symbol in PreviewQuantResearchScope.symbols) {
        for (final interval in PreviewQuantResearchScope.intervals) {
          final frame = PreviewQuantResearchScope(symbol, interval).timeframeMs;
          if (frame == null) continue;
          final match = retained.remove(_scopedDigest(symbol, frame, strategy.scope));
          if (match == null) continue;
          if (match.frame != frame) {
            throw const FormatException('Native research scope frame');
          }
          runs.add(QuantNativeSavedRun._(
            strategyTitle: strategy.title,
            symbol: symbol,
            interval: interval,
            receipt: match.receipt,
          ));
        }
      }
    }
    // Coverage end is not a creation or modification timestamp.
    runs.sort((a, b) {
      final end = b.receipt.window.end.compareTo(a.receipt.window.end);
      if (end != 0) return end;
      final symbol = a.symbol.compareTo(b.symbol);
      if (symbol != 0) return symbol;
      final frame = a.interval.compareTo(b.interval);
      return frame != 0 ? frame : a.strategyTitle.compareTo(b.strategyTitle);
    });
    return List.unmodifiable(runs);
  }

  Future<PreviewDeepReceipt?> read({
    required String symbol,
    required int timeframeMs,
    required PineWorkspaceScript script,
  }) async {
    final scope = _scope(symbol, timeframeMs, script);
    await _writes;
    final raw = await _storage.read(key: storageKey);
    PreviewDeepReceipt? result;
    final seen = <String>{};
    for (final row in _open(raw)) {
      final saved = _decode(row);
      if (!seen.add(saved.scope)) {
        throw const FormatException('Duplicate native research scope');
      }
      if (saved.scope == scope && saved.frame == timeframeMs) {
        result = saved.receipt;
      }
    }
    return result;
  }
}
