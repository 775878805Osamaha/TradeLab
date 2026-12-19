import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'preview34_quant_intent_receipt.dart';
import 'preview34_quant_risk_receipt.dart';

/// A blocked development audit object, not a quote, proposal or permission.
final class QuantResearchTradeTicket {
  QuantResearchTradeTicket._(this.issuedAt, this.expiresAt);
  final int issuedAt;
  final int expiresAt;
  static const maxBytes = 8192;
  static const _ttl = 900;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  static Never _invalid() =>
      throw const FormatException('Invalid research trade ticket');

  static String _canonical(Map<String, dynamic> object) =>
      jsonEncode(SplayTreeMap<String, dynamic>.of(object));

  static QuantResearchTradeTicket parse(
    String input, {
    required String expectedDigest,
    required QuantIntentReceipt backtest,
    required QuantRiskReceipt risk,
    required int now,
  }) {
    if (input.length > maxBytes ||
        utf8.encode(input).length > maxBytes ||
        expectedDigest.length != 64 ||
        !_hash.hasMatch(expectedDigest)) {
      _invalid();
    }
    final outer = jsonDecode(input);
    if (outer is! Map<String, dynamic> ||
        outer.length != 3 ||
        _canonical(outer) != input.trim() ||
        !const {'expired', 'within_research_window'}
            .contains(outer['freshness'])) {
      _invalid();
    }
    final raw = outer['body'];
    if (raw is! String ||
        outer['sha256'] != expectedDigest ||
        sha256.convert(utf8.encode(raw)).toString() != expectedDigest) {
      _invalid();
    }
    final linkedRisk = QuantRiskReceipt.parse(risk.envelope, backtest);
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> || backtest.status != 'BACKTESTED') {
      _invalid();
    }
    final issued = value['issued_at_utc_seconds'];
    if (issued is! int ||
        issued < 0 ||
        issued > now ||
        issued > 8640000000000 - _ttl ||
        linkedRisk.closedTrades == null) {
      _invalid();
    }
    final expected = _canonical({
      'schema': 'tradelab.quant.research-trade-ticket.v1',
      'scope': 'local_development_research_only',
      'experiment_sha256': backtest.experiment,
      'strategy_revision_sha256': backtest.strategyRevision,
      'strategy_state': 'DRAFT',
      'backtest_receipt_sha256': backtest.digest,
      'risk_review_sha256': linkedRisk.digest,
      'historical_market_sha256': backtest.backtest!['market_sha256'],
      'development_data_sha256': backtest.developmentData,
      'engine_sha256': backtest.engine,
      'confirmed_closed_trades': linkedRisk.closedTrades,
      'risk_review_reasons': linkedRisk.reasons,
      'issued_at_utc_seconds': issued,
      'expires_at_utc_seconds': issued + _ttl,
      'market_snapshot': null,
      'proposal': null,
      'unknown_fields': [
        'market_snapshot',
        'direction',
        'entry',
        'stop',
        'target',
        'quantity',
        'execution_costs',
      ],
      'decision': 'blocked_no_authority',
      'qualification': false,
      'risk_approval': false,
      'paper_eligible': false,
      'execution_allowed': false,
      'live_order_authority': false,
    });
    // Canonical bytes reject duplicate keys and a locally re-hashed decision.
    if (raw != expected) _invalid();
    return QuantResearchTradeTicket._(issued, issued + _ttl);
  }
}
