import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'preview34_quant_intent_receipt.dart';

/// A local research explanation, never an authorization.
final class QuantRiskReceipt {
  QuantRiskReceipt._(
      this.envelope, this.closedTrades, this.minimumTrades, this.reasons);
  final String envelope;
  String get digest => (jsonDecode(envelope) as Map<String, dynamic>)['sha256'] as String;
  final int? closedTrades;
  final int minimumTrades;
  final List<String> reasons;
  static const maxBytes = 4096;
  static const notAssessed = [
    'return_fraction',
    'drawdown_fraction',
    'profit_factor',
    'monthly_trade_count',
    'execution_risk_limits',
  ];

  static Never _invalid() => throw const FormatException('Invalid risk review');

  static bool _keys(Object? value, Set<String> keys) =>
      value is Map<String, dynamic> &&
      value.length == keys.length &&
      keys.every(value.containsKey);

  static bool _matches(Object? value, List<String> expected) =>
      value is List &&
      value.length == expected.length &&
      expected.asMap().entries.every((e) => value[e.key] == e.value);

  static QuantRiskReceipt parse(String input, QuantIntentReceipt backtest) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes) {
      _invalid();
    }
    final wire = jsonDecode(input);
    if (!_keys(wire, {'body', 'sha256'})) _invalid();
    final raw = wire['body'];
    if (raw is! String ||
        sha256.convert(utf8.encode(raw)).toString() != wire['sha256']) {
      _invalid();
    }
    final doc = jsonDecode(raw);
    if (!_keys(doc, {
      'schema',
      'experiment_sha256',
      'backtest_receipt_sha256',
      'backtest_status',
      'closed_trades',
      'minimum_trades',
      'reason_codes',
      'not_assessed',
      'risk_approval',
      'paper_eligible',
    })) _invalid();
    final trades = doc['closed_trades'];
    final minimum = doc['minimum_trades'];
    if (doc['schema'] != 'tradelab.quant.intent-risk-review.v1' ||
        doc['experiment_sha256'] != backtest.experiment ||
        doc['backtest_receipt_sha256'] != backtest.digest ||
        doc['backtest_status'] != backtest.status ||
        trades != backtest.backtest?['closed_trades'] ||
        (trades != null && trades is! int) ||
        minimum is! int ||
        minimum < 1 ||
        minimum > 100000 ||
        doc['risk_approval'] != false ||
        doc['paper_eligible'] != false ||
        !_matches(doc['not_assessed'], notAssessed)) _invalid();
    final reasons = [
      'development_only_no_independent_validation',
      if (trades == null)
        'no_completed_backtest'
      else if ((trades as int) < minimum)
        'insufficient_trades',
    ];
    if (!_matches(doc['reason_codes'], reasons)) _invalid();
    return QuantRiskReceipt._(
        input, trades as int?, minimum, List.unmodifiable(reasons));
  }
}
