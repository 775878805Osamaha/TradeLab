import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

enum RugAuthorityState { observedPresent, observedAbsent, unknown }

typedef RugAuthorityObservation = ({RugAuthorityState state, String? address});

/// Displays one already projected CLI observation. Not an RPC client, source
/// verifier, Risk Officer assessment, or broker authorization.
final class QuantRugEvidence {
  QuantRugEvidence._(
    this.mint,
    this.cluster,
    this.source,
    this.slot,
    this.mintStatus,
    this.mintAuthority,
    this.freezeAuthority,
    this.capture,
    this.largestPin,
    this.accountsPin,
    this.contextStatus,
  );
  final String mint, cluster, source, mintStatus;
  final int slot;
  final RugAuthorityObservation mintAuthority, freezeAuthority;
  // Mint pin, receipt time, evaluation cutoff and maximum age.
  final (String, int, int, int) capture;
  // A mint-only audit cannot identify a particular ranked-account sample.
  final String? largestPin, accountsPin, contextStatus;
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
      throw const FormatException('Invalid pinned RUG evidence');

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

  static QuantRugEvidence parse(String input,
      {required String expectedDigest}) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes) {
      _invalid();
    }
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
        outer['task'] != 'observe_token_authorities' ||
        outer['alias'] != 'rug' ||
        outer['skill'] != 'token_security' ||
        outer['selection_kind'] != 'evidence_query_not_dispatch' ||
        outer['evidence_hash_scope'] != 'canonical_projection_not_persisted' ||
        outer['canonical_role_count'] is! int ||
        outer['canonical_role_count'] != _roles.length ||
        outer['new_execution'] != false ||
        outer['model_provider_used'] != false ||
        outer['deterministic_adapter_evaluated'] != true ||
        !_denials.every((key) => outer[key] == false) ||
        !_sameList(outer['selected_roles'], ['strategy_auditor']) ||
        outer['evidence_sha256'] != pin) {
      _invalid();
    }
    final evidence = _object(outer['evidence'], {
      'schema',
      'profile',
      'network',
      'cluster',
      'source',
      'mint',
      'context_slot',
      'mint_status',
      'mint_capture_sha256',
      'mint_received_at_ms',
      'evaluation_ms',
      'max_age_ms',
      'requested_commitment',
      'finality_attested',
      'checks',
      'unknown_reasons',
      'disqualification_reasons',
      'finding',
      'observational_context',
      'decision',
      ..._denials,
    });
    final source = evidence['source'];
    final status = evidence['mint_status'];
    final cluster = evidence['cluster'];
    if (evidence['schema'] !=
            'tradelab.solana.experimental_authorities_review.v1' ||
        evidence['profile'] != 'strict_legacy_spl_authorities_research_only' ||
        evidence['network'] != 'solana' ||
        source is! String ||
        _source.stringMatch(source) != source ||
        cluster is! String ||
        !const {'mainnet-beta', 'devnet', 'testnet'}.contains(cluster) ||
        status is! String ||
        !const {
          'observed_legacy_mint',
          'stale',
          'account_missing',
          'program_unsupported',
          'token_2022_unsupported'
        }.contains(status) ||
        evidence['requested_commitment'] != 'finalized' ||
        evidence['finality_attested'] != false ||
        evidence['decision'] != 'blocked_no_authority' ||
        !_denials.every((key) => evidence[key] == false)) {
      _invalid();
    }
    final mint = _key(evidence['mint']);
    final slot = _uint(evidence['context_slot']);
    final captured = _uint(evidence['mint_received_at_ms']);
    final evaluated = _uint(evidence['evaluation_ms']);
    final maxAge = _uint(evidence['max_age_ms'], 86400000);
    final mintPin = _fingerprint(evidence['mint_capture_sha256']);
    if (maxAge == 0 ||
        evaluated < captured ||
        (evaluated - captured > maxAge) != (status == 'stale')) _invalid();

    final observed = status == 'observed_legacy_mint';
    final unknown = <String>[];
    final disqualified = <String>[];
    final checks = evidence['checks'];
    if (checks is! List || checks.length != 3) _invalid();

    RugAuthorityObservation authority(int index, String rule) {
      final row = _object(checks[index], {
        'rule',
        'observation',
        'outcome',
        'authority_address',
      });
      final state = row['observation'];
      final value = row['authority_address'];
      if (row['rule'] != rule) _invalid();
      if (!observed &&
          state == 'unknown' &&
          value == null &&
          row['outcome'] == 'unavailable') {
        unknown.add('${rule}_unknown');
        return (state: RugAuthorityState.unknown, address: null);
      }
      if (observed &&
          state == 'present' &&
          row['outcome'] == 'disqualifying_observation') {
        disqualified.add('${rule}_present');
        return (state: RugAuthorityState.observedPresent, address: _key(value));
      }
      if (observed &&
          state == 'absent' &&
          value == null &&
          row['outcome'] == 'no_authority_observed') {
        return (state: RugAuthorityState.observedAbsent, address: null);
      }
      _invalid();
    }

    final mintAuthority = authority(0, 'mint_authority');
    final freezeAuthority = authority(1, 'freeze_authority');
    final developer = _object(checks[2], {
      'rule',
      'outcome',
      'experimental_threshold_bps',
      'observed_developer_share',
    });
    if (developer['rule'] != 'developer_concentration' ||
        developer['outcome'] != 'unavailable' ||
        developer['experimental_threshold_bps'] is! int ||
        developer['experimental_threshold_bps'] != 400 ||
        developer['observed_developer_share'] != null) _invalid();
    unknown.add('developer_concentration_unverified');
    final finding = disqualified.isEmpty
        ? 'insufficient_evidence'
        : 'disqualifying_observations';
    if (!_sameList(evidence['unknown_reasons'], unknown) ||
        !_sameList(evidence['disqualification_reasons'], disqualified) ||
        evidence['finding'] != finding) _invalid();

    final context = evidence['observational_context'];
    String? largestPin, accountsPin, contextStatus;
    if (context != null) {
      final contextRow = _object(context, {
        'status',
        'largest_capture_sha256',
        'accounts_capture_sha256',
        'use',
      });
      if (!observed ||
          contextRow['use'] != 'record_only_not_developer_evidence') {
        _invalid();
      }
      largestPin = _fingerprint(contextRow['largest_capture_sha256']);
      if (largestPin == mintPin) _invalid();
      final accountPin = contextRow['accounts_capture_sha256'];
      if (accountPin == null) {
        if (contextRow['status'] !=
            'observed_same_slot_largest_token_accounts') {
          _invalid();
        }
      } else {
        accountsPin = _fingerprint(accountPin);
        if (accountsPin == mintPin || accountsPin == largestPin) _invalid();
        if (!const {
          'partial_missing_requested_accounts',
          'observed_ranked_prefix_account_authorities'
        }.contains(contextRow['status'])) {
          _invalid();
        }
      }
      contextStatus = contextRow['status'] as String;
    }

    final roles = outer['roles'];
    if (roles is! List || roles.length != _roles.length) _invalid();
    for (var i = 0; i < roles.length; i++) {
      final role =
          _object(roles[i], {'id', 'label', 'selected', 'state', 'tasks'});
      final isSelected = _roles[i] == 'strategy_auditor';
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
        if (task['task'] != 'inspect_pinned_solana_authorities' ||
            task['disposition'] != finding ||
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
    return QuantRugEvidence._(
      mint,
      cluster,
      source,
      slot,
      status,
      mintAuthority,
      freezeAuthority,
      (mintPin, captured, evaluated, maxAge),
      largestPin,
      accountsPin,
      contextStatus,
    );
  }
}
