import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Structural and checksum verification only. The author is not authenticated.
final class QuantIntentReceipt {
  QuantIntentReceipt._(this.envelope, this._body);
  final String envelope;
  String get digest => (jsonDecode(envelope) as Map<String, dynamic>)['sha256'] as String;
  final Map<String, dynamic> _body;

  static const maxBytes = 16 * 1024;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static final _decimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$');
  static const _pins = {
    'experiment_sha256',
    'strategy_revision_sha256',
    'development_plan_sha256',
    'development_data_sha256',
    'engine_sha256',
  };
  static const _runPins = {
    'source_sha256',
    'input_sha256',
    'market_sha256',
    'strategy_sha256',
  };
  static const metrics = {
    'final_equity',
    'final_net_profit',
    'final_open_profit',
    'max_drawdown',
  };

  static Never _invalid() =>
      throw const FormatException('Invalid research receipt');
  static bool _keys(Object? value, Set<String> keys) =>
      value is Map<String, dynamic> &&
      value.length == keys.length &&
      keys.every(value.containsKey);
  static bool _isHash(Object? value) =>
      value is String && _hash.hasMatch(value);
  static bool _int(Object? n, int min, int max) =>
      n is int && n >= min && n <= max;

  static QuantIntentReceipt parse(String input) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes)
      _invalid();
    final outer = jsonDecode(input);
    if (!_keys(outer, {'body', 'sha256'})) _invalid();
    final raw = outer['body'];
    final digest = outer['sha256'];
    if (raw is! String ||
        !_isHash(digest) ||
        sha256.convert(utf8.encode(raw)).toString() != digest)
      _invalid();
    final value = jsonDecode(raw);
    if (!_keys(value, {
      ..._pins,
      'schema',
      'scope',
      'status',
      'executed',
      'validation_performed',
      'paper_eligible',
      'compile',
      'backtest',
    }))
      _invalid();
    final doc = value as Map<String, dynamic>;
    if (doc['schema'] != 'tradelab.quant.intent-backtest.v1' ||
        doc['scope'] != 'local_binance_spot_development_only' ||
        !identical(doc['validation_performed'], false) ||
        !identical(doc['paper_eligible'], false) ||
        !_pins.every((key) => _isHash(doc[key])))
      _invalid();
    final status = doc['status'];
    if (!{
          'COMPILE_REJECTED',
          'BACKTEST_REJECTED',
          'BACKTESTED',
        }.contains(status) ||
        !identical(doc['executed'], status == 'BACKTESTED'))
      _invalid();
    final compile = doc['compile'];
    if (!_keys(compile, {'outcome', 'script_kind', 'diagnostics'})) _invalid();
    final kind = compile['script_kind'];
    final outcome = compile['outcome'];
    if (!{'accepted', 'rejected', 'not_checked'}.contains(outcome) ||
        (status == 'COMPILE_REJECTED'
            ? outcome == 'accepted' || kind != null
            : outcome != 'accepted' || !{'strategy', 'indicator'}.contains(kind)) ||
        (status == 'BACKTESTED' && kind != 'strategy')) {
      _invalid();
    }
    final errors = compile['diagnostics'];
    if (errors is! List || errors.length > 32) _invalid();
    for (final error in errors) {
      if (!_keys(error, {'code', 'line', 'column'})) _invalid();
      final code = error['code'];
      if (code is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(code) ||
          (error['line'] != null && !_int(error['line'], 1, 32768)) ||
          (error['column'] != null && !_int(error['column'], 1, 32768)))
        _invalid();
    }

    final run = doc['backtest'];
    if (status == 'BACKTESTED') {
      if (!_keys(run, {
            ..._runPins,
            ...metrics,
            'bars',
            'fills',
            'closed_trades',
          }) ||
          !_runPins.every((key) => _isHash(run[key])) ||
          !_int(run['bars'], 1, 100000) ||
          !_int(run['fills'], 0, 1000000000) ||
          !_int(run['closed_trades'], 0, run['fills'] as int))
        _invalid();
      for (final key in metrics) {
        final m = run[key];
        if (m is! String ||
            m.length > 64 ||
            !_decimal.hasMatch(m) ||
            double.tryParse(m)?.isFinite != true)
          _invalid();
      }
    } else if (run != null) {
      _invalid();
    }
    return QuantIntentReceipt._(input, Map.unmodifiable(doc));
  }

  String get status => _body['status'] as String;
  String get plan => _body['development_plan_sha256'] as String;
  String get experiment => _body['experiment_sha256'] as String;
  String get strategyRevision => _body['strategy_revision_sha256'] as String;
  String get engine => _body['engine_sha256'] as String;
  String get developmentData => _body['development_data_sha256'] as String;
  Map<String, dynamic>? get backtest => _body['backtest'] == null
      ? null
      : Map.unmodifiable(_body['backtest'] as Map);
  List<dynamic> get diagnostics => List.unmodifiable(
    (_body['compile']['diagnostics'] as List).map(
      (e) => Map.unmodifiable(e as Map),
    ),
  );
}
