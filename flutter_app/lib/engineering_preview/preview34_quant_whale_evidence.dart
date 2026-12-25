import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

enum WhaleInspectionAge { evaluationAhead, historical, withinWindow }

/// Address-free projection of locally pinned WHALE capture evidence.
final class QuantWhaleEvidence {
  QuantWhaleEvidence._(
      this.cluster,
      this.source,
      this.slot,
      this.decimals,
      this.rows,
      this.supply,
      this.rankTotal,
      this.largestAccount,
      this.unaccounted,
      this.groupStatus,
      this.missingRows,
      this.largestGroup,
      this.mintDigest,
      this.capture,
      this.largestPin,
      this.accountsPin,
      this.oldestReceivedMs);
  final String mintDigest;
  final String cluster, source, groupStatus;
  final int slot, decimals, rows;
  final int? missingRows;
  final BigInt supply, rankTotal, largestAccount, unaccounted;
  final BigInt? largestGroup;
  // Mint pin, receipt time, evaluation cutoff and maximum age.
  final (String, int, int, int) capture;
  final String largestPin;
  final String? accountsPin;
  final int oldestReceivedMs;
  int get evaluatedMs => capture.$3;
  int get maxAgeMs => capture.$4;
  int get oldestAgeAtEvaluationMs => evaluatedMs - oldestReceivedMs;

  /// Compare the entire sample with the device clock at inspection. A valid
  /// historical projection remains useful even after its age window closes.
  WhaleInspectionAge ageAtInspection(int inspectedMs) {
    if (inspectedMs < evaluatedMs) return WhaleInspectionAge.evaluationAhead;
    return inspectedMs - oldestReceivedMs > maxAgeMs
        ? WhaleInspectionAge.historical
        : WhaleInspectionAge.withinWindow;
  }

  static const maxBytes = 16 * 1024;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static final _source = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _label = RegExp(r'^[A-Za-z ]{1,64}$');
  static const _digits =
      '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  static final _roles = ('chief_quant market_scout technical_analysis fundamental_analysis '
          'order_flow liquidation_analysis market_sentiment news_analysis market_regime '
          'forecasting strategy_research factor_discovery reinforcement_learning '
          'market_structure bull_researcher bear_researcher risk_management '
          'portfolio_management backtesting strategy_optimization paper_execution '
          'exit_management performance_evaluation strategy_auditor')
      .split(' ');
  static const _denials = {
    'qualification',
    'risk_approval',
    'paper_eligible',
    'execution_allowed',
    'live_order_authority',
  };

  static Never _invalid() =>
      throw const FormatException('Invalid pinned WHALE evidence');

  static Map<String, dynamic> _object(Object? v, Set<String> fields) {
    if (v is! Map<String, dynamic> ||
        v.length != fields.length ||
        !fields.every(v.containsKey)) {
      _invalid();
    }
    return v;
  }

  static String _fingerprint(Object? v) {
    if (v is! String || v.length != 64 || !_hash.hasMatch(v)) _invalid();
    return v;
  }

  static int _uint(Object? v, [int max = 9007199254740991]) {
    if (v is! int || v < 0 || v > max) _invalid();
    return v;
  }

  static String _key(Object? v) {
    if (v is! String || v.length < 32 || v.length > 44) _invalid();
    var n = BigInt.zero;
    final base = BigInt.from(58);
    var leading = 0;
    while (leading < v.length && v[leading] == '1') {
      leading++;
    }
    for (var i = 0; i < v.length; i++) {
      final digit = _digits.indexOf(v[i]);
      if (digit < 0) _invalid();
      n = n * base + BigInt.from(digit);
    }
    if (leading + (n.bitLength + 7) ~/ 8 != 32) _invalid();
    return v;
  }

  static Object? _ordered(Object? v) => switch (v) {
        Map<String, dynamic> map => SplayTreeMap<String, Object?>.of(
            {for (final e in map.entries) e.key: _ordered(e.value)}),
        List list => list.map(_ordered).toList(),
        _ => v,
      };

  static bool _sameList(Object? v, List<String> expected) =>
      v is List &&
      v.length == expected.length &&
      expected.asMap().entries.every((e) => e.value == v[e.key]);

  static final _rawAmount = RegExp(r'^(?:0|[1-9][0-9]{0,19})$');
  static final _u64 = (BigInt.one << 64) - BigInt.one;

  static BigInt _amount(Object? value) {
    if (value is! String || _rawAmount.stringMatch(value) != value) _invalid();
    final n = BigInt.parse(value);
    if (n > _u64) _invalid();
    return n;
  }

  static QuantWhaleEvidence parse(String input,
      {required String expectedDigest}) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes)
      _invalid();
    final pin = _fingerprint(expectedDigest);
    final outer = _object(jsonDecode(input), {
      'schema',
      'scope',
      'task',
      'alias',
      'skill',
      'selection_kind',
      'selected_roles',
      'canonical_role_count',
      'roles',
      'evidence',
      'evidence_sha256',
      'evidence_hash_scope',
      'new_execution',
      'deterministic_adapter_evaluated',
      'model_provider_used',
      ..._denials,
    });
    if (outer['schema'] != 'tradelab.quant.desk-onchain-role-evidence.v1' ||
        outer['scope'] != 'owner_local_pinned_solana_research_only' ||
        outer['task'] != 'observe_onchain_concentration' ||
        outer['alias'] != 'whale' ||
        outer['skill'] != 'holder_and_wallet_observation' ||
        outer['selection_kind'] != 'evidence_query_not_dispatch' ||
        outer['evidence_hash_scope'] != 'canonical_projection_not_persisted' ||
        outer['canonical_role_count'] is! int ||
        outer['canonical_role_count'] != _roles.length ||
        outer['new_execution'] != false ||
        outer['model_provider_used'] != false ||
        outer['deterministic_adapter_evaluated'] != true ||
        !_denials.every((key) => outer[key] == false) ||
        !_sameList(outer['selected_roles'], ['order_flow']) ||
        outer['evidence_sha256'] != pin) {
      _invalid();
    }
    final evidence = _object(outer['evidence'], {
      'schema',
      'network',
      'cluster',
      'source',
      'mint',
      'program',
      'context_slot',
      'mint_capture_sha256',
      'largest_capture_sha256',
      'mint_received_at_ms',
      'largest_received_at_ms',
      'evaluation_ms',
      'max_age_ms',
      'requested_commitment',
      'finality_attested',
      'decimals',
      'mint_supply_raw',
      'ranked_token_accounts',
      'account_authority_groups',
      'token_account_addresses_disclosed',
      'owner_authority_addresses_disclosed',
      'beneficial_owners_verified',
      'full_holder_coverage',
      'linked_wallets',
      'developer_concentration',
      'wallet_flow',
      'mint_safety_assessed',
    });
    final cluster = evidence['cluster'];
    final source = evidence['source'];
    if (evidence['schema'] != 'tradelab.solana.whale_observations.v1' ||
        evidence['network'] != 'solana' ||
        cluster is! String ||
        !const {'mainnet-beta', 'devnet', 'testnet'}.contains(cluster) ||
        source is! String ||
        _source.stringMatch(source) != source ||
        evidence['program'] != 'TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA' ||
        evidence['requested_commitment'] != 'finalized' ||
        !const {
          'finality_attested',
          'token_account_addresses_disclosed',
          'owner_authority_addresses_disclosed',
          'beneficial_owners_verified',
          'full_holder_coverage',
          'mint_safety_assessed'
        }.every((key) => evidence[key] == false) ||
        !const {'linked_wallets', 'developer_concentration', 'wallet_flow'}
            .every((key) => evidence[key] == null)) _invalid();
    final mint = _key(evidence['mint']);
    final slot = _uint(evidence['context_slot']);
    final decimals = _uint(evidence['decimals'], 255);
    final evaluated = _uint(evidence['evaluation_ms']);
    final maxAge = _uint(evidence['max_age_ms'], 86400000);
    final mintPin = _fingerprint(evidence['mint_capture_sha256']);
    final largestPin = _fingerprint(evidence['largest_capture_sha256']);
    if (largestPin == mintPin) _invalid();
    var oldestReceivedMs = evaluated;
    void fresh(Object? value) {
      final seen = _uint(value);
      if (maxAge == 0 || evaluated < seen || evaluated - seen > maxAge)
        _invalid();
      if (seen < oldestReceivedMs) oldestReceivedMs = seen;
    }

    fresh(evidence['mint_received_at_ms']);
    fresh(evidence['largest_received_at_ms']);
    final supply = _amount(evidence['mint_supply_raw']);
    if (supply == BigInt.zero) _invalid();
    BigInt shares(Object? raw) {
      final row = _object(raw, {'amount_raw', 'observed_supply_share'});
      final ratio =
          _object(row['observed_supply_share'], {'numerator', 'denominator'});
      final amount = _amount(row['amount_raw']);
      if (_amount(ratio['numerator']) != amount ||
          _amount(ratio['denominator']) != supply ||
          amount > supply) _invalid();
      return amount;
    }

    final ranks = _object(evidence['ranked_token_accounts'], {
      'scope',
      'rows_observed',
      'rpc_rows_cap',
      'ranked_balance',
      'unaccounted_supply_raw',
      'largest_observed_token_account',
    });
    final rows = _uint(ranks['rows_observed'], 20);
    if (rows == 0 ||
        _uint(ranks['rpc_rows_cap'], 20) != 20 ||
        ranks['scope'] != 'observed_token_accounts_only') _invalid();
    final rankTotal = shares(ranks['ranked_balance']);
    final largest = shares(ranks['largest_observed_token_account']);
    final unaccounted = _amount(ranks['unaccounted_supply_raw']);
    if (largest == BigInt.zero ||
        largest > rankTotal ||
        largest * BigInt.from(rows) < rankTotal ||
        rankTotal + unaccounted != supply) _invalid();
    final groups = _object(evidence['account_authority_groups'], {
      'scope',
      'status',
      'capture_sha256',
      'received_at_ms',
      'prefix_rows_requested',
      'matched_rows_observed',
      'missing_rows',
      'group_count',
      'prefix_balance',
      'largest_observed_authority_group',
    });
    final groupStatus = groups['status'];
    if (groups['scope'] != 'observed_spl_authority_not_beneficial_ownership' ||
        groupStatus is! String ||
        !const {
          'not_supplied',
          'withheld_missing_requested_accounts',
          'observed_ranked_prefix'
        }.contains(groupStatus)) _invalid();
    int? missing;
    BigInt? largestGroup;
    String? accountsPin;
    if (groupStatus == 'not_supplied') {
      if (!const {
        'capture_sha256',
        'received_at_ms',
        'prefix_rows_requested',
        'matched_rows_observed',
        'missing_rows',
        'group_count',
        'prefix_balance',
        'largest_observed_authority_group'
      }.every((k) => groups[k] == null)) _invalid();
    } else {
      accountsPin = _fingerprint(groups['capture_sha256']);
      if (accountsPin == mintPin || accountsPin == largestPin) _invalid();
      fresh(groups['received_at_ms']);
      final requested =
          _uint(groups['prefix_rows_requested'], rows < 10 ? rows : 10);
      final matched = _uint(groups['matched_rows_observed'], requested);
      missing = _uint(groups['missing_rows'], requested);
      if (requested == 0 || matched + missing != requested) _invalid();
      if (groupStatus == 'withheld_missing_requested_accounts') {
        if (missing == 0 ||
            groups['group_count'] != null ||
            groups['prefix_balance'] != null ||
            groups['largest_observed_authority_group'] != null) _invalid();
      } else {
        if (missing != 0) _invalid();
        final count = _uint(groups['group_count'], requested);
        final balance = shares(groups['prefix_balance']);
        largestGroup = shares(groups['largest_observed_authority_group']);
        if (count == 0 ||
            largestGroup < largest ||
            largestGroup > balance ||
            balance > rankTotal ||
            largestGroup * BigInt.from(count) < balance ||
            (requested == rows && balance != rankTotal)) _invalid();
      }
    }
    final roles = outer['roles'];
    if (roles is! List || roles.length != _roles.length) _invalid();
    for (var i = 0; i < roles.length; i++) {
      final role =
          _object(roles[i], {'id', 'label', 'selected', 'state', 'tasks'});
      final isSelected = _roles[i] == 'order_flow';
      final label = role['label'];
      final tasks = role['tasks'];
      if (role['id'] != _roles[i] ||
          label is! String ||
          _label.stringMatch(label) != label ||
          role['selected'] != isSelected ||
          role['state'] !=
              (isSelected ? 'observed_deterministic' : 'unrelated') ||
          tasks is! List ||
          tasks.length != (isSelected ? 1 : 0)) _invalid();
      if (isSelected) {
        final task = _object(tasks.single, {
          'task',
          'disposition',
          'receipt_sha256',
          'related_receipt_sha256'
        });
        if (task['task'] != 'inspect_pinned_solana_ranked_accounts' ||
            task['disposition'] != 'observed_ranked_token_accounts' ||
            task['receipt_sha256'] != pin ||
            task['related_receipt_sha256'] != mintPin) _invalid();
      }
    }
    // Canonical raw bytes detect duplicate keys; the separately supplied
    // projection digest is independent of the claim in the outer envelope.
    if (jsonEncode(_ordered(outer)) != input.trim() ||
        sha256
                .convert(utf8.encode(jsonEncode(_ordered(evidence))))
                .toString() !=
            pin) {
      _invalid();
    }
    return QuantWhaleEvidence._(cluster, source, slot, decimals, rows, supply,
        rankTotal, largest, unaccounted, groupStatus, missing, largestGroup, sha256.convert(utf8.encode(mint)).toString(),
        (mintPin, _uint(evidence['mint_received_at_ms']), evaluated, maxAge),
        largestPin, accountsPin, oldestReceivedMs);
  }
}
