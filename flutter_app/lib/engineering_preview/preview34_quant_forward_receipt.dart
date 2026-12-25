import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'preview34_quant_intent_receipt.dart';

/// Verifies linkage and shape, not the identity or authority of the producer.
final class QuantForwardReceipt {
  QuantForwardReceipt._(this.envelope, this.bars, this.fills, this.closed,
      this.open, this.end, this.totalBars);
  final String envelope;
  final int? bars, fills, closed;
  final DateTime open, end;
  final int totalBars;
  static const maxBytes = 32768;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static final _decimal = RegExp(r'^-?[0-9]+(?:\.[0-9]+)?$');
  static const _pins = {
    'source_sha256',
    'input_sha256',
    'market_sha256',
    'strategy_sha256'
  };
  static Never _bad() =>
      throw const FormatException('Invalid forward diagnostic');
  static bool _keys(Object? obj, Set<String> keys) =>
      obj is Map<String, dynamic> &&
      obj.length == keys.length &&
      keys.every(obj.containsKey);
  static bool _selectedRange(Object? obj, int start, int end) =>
      obj is List &&
      obj.length == 2 &&
      obj[0] is int &&
      obj[1] is int &&
      obj[0] == start &&
      obj[1] == end;

  static QuantForwardReceipt parse(String wire, QuantIntentReceipt parent) {
    if (wire.length > maxBytes || utf8.encode(wire).length > maxBytes) _bad();
    final outer = jsonDecode(wire);
    if (!_keys(outer, {'body', 'sha256'})) _bad();
    final raw = outer['body'];
    if (raw is! String ||
        sha256.convert(utf8.encode(raw)).toString() != outer['sha256']) _bad();
    final doc = jsonDecode(raw);
    if (!_keys(doc, {
      'schema',
      'scope',
      'experiment_sha256',
      'strategy_revision_sha256',
      'development_data_sha256',
      'backtest_receipt_sha256',
      'engine_sha256',
      'selection_warning',
      'independent_holdout',
      'qualification',
      'paper_eligible',
      'prior_context_range',
      'embargo_range',
      'evaluation_range',
      'evaluation_open_ms',
      'evaluation_end_ms',
      'status',
      'result',
    })) _bad();
    final total = parent.backtest?['bars'];
    final engine = doc['engine_sha256'];
    if (parent.status != 'BACKTESTED' ||
        total is! int ||
        total < 400 ||
        doc['schema'] != 'tradelab.quant.intent-forward-diagnostic.v1' ||
        doc['scope'] != 'local_binance_spot_development_only' ||
        doc['selection_warning'] !=
            'full_development_already_available_not_out_of_sample' ||
        doc['experiment_sha256'] != parent.experiment ||
        doc['strategy_revision_sha256'] != parent.strategyRevision ||
        doc['development_data_sha256'] != parent.developmentData ||
        doc['backtest_receipt_sha256'] != parent.digest ||
        engine is! String ||
        !_hash.hasMatch(engine) ||
        ['independent_holdout', 'qualification', 'paper_eligible']
            .any((k) => doc[k] != false)) _bad();
    final split = total ~/ 2;
    final start = split + 5;
    final open = doc['evaluation_open_ms'], end = doc['evaluation_end_ms'];
    if (!_selectedRange(doc['prior_context_range'], 0, split) ||
        !_selectedRange(doc['embargo_range'], split, start) ||
        !_selectedRange(doc['evaluation_range'], start, total) ||
        open is! int ||
        end is! int ||
        open < 0 ||
        end <= open ||
        end > 253402300799999) _bad();
    final result = doc['result'];
    int? bars, fills, closed;
    if (doc['status'] == 'DEVELOPMENT_DIAGNOSTIC') {
      if (!_keys(result, {
        'bars',
        'fills',
        'closed_trades',
        ..._pins,
        ...QuantIntentReceipt.metrics
      })) _bad();
      final b = result['bars'],
          f = result['fills'],
          c = result['closed_trades'];
      if (b is! int ||
          b != total - start ||
          f is! int ||
          f < 0 ||
          c is! int ||
          c < 0 ||
          c > f ||
          result['source_sha256'] != parent.backtest?['source_sha256'] ||
          result['input_sha256'] != parent.backtest?['input_sha256'] ||
          !_pins.every((k) => result[k] is String && _hash.hasMatch(result[k])))
        _bad();
      for (final key in QuantIntentReceipt.metrics) {
        final value = result[key];
        if (value is! String ||
            value.length > 64 ||
            !_decimal.hasMatch(value) ||
            double.tryParse(value)?.isFinite != true) _bad();
      }
      bars = b;
      fills = f;
      closed = c;
    } else if (doc['status'] != 'DIAGNOSTIC_REJECTED' || result != null) {
      _bad();
    }
    return QuantForwardReceipt._(
        wire,
        bars,
        fills,
        closed,
        DateTime.fromMillisecondsSinceEpoch(open, isUtc: true),
        DateTime.fromMillisecondsSinceEpoch(end, isUtc: true),
        total);
  }
}
