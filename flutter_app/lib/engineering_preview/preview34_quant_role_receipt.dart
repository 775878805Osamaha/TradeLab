import 'dart:convert';

import 'package:crypto/crypto.dart';

typedef QuantRoleStep = ({
  String role,
  String task,
  String status,
  String digest,
});

/// Local development evidence. A checksum is not an authenticated signature.
final class QuantRoleReceipt {
  QuantRoleReceipt._(
    this.envelope,
    this.experiment,
    this.state,
    this.stages,
    this.pending,
  );

  final String envelope, experiment, state;
  final List<QuantRoleStep> stages;
  final List<String> pending;

  static const maxBytes = 8 * 1024;
  static const roles = [
    'chief_of_staff',
    'market_scout',
    'strategy_researcher',
    'independent_validator',
    'portfolio_manager',
    'risk_officer',
    'execution_trader',
  ];
  static const _steps = [
    (0, 'verify_intent', {'accepted'}),
    (1, 'inspect_confirmed_market', {'observed'}),
    (
      2,
      'compile_and_backtest',
      {'BACKTESTED', 'BACKTEST_REJECTED', 'COMPILE_REJECTED'},
    ),
    (
      2,
      'forward_development_diagnostic',
      {'DEVELOPMENT_DIAGNOSTIC', 'DIAGNOSTIC_REJECTED'},
    ),
  ];
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static bool _digest(Object? v) =>
      v is String && v.length == 64 && _hash.hasMatch(v);
  static bool _keys(Object? v, Set<String> keys) =>
      v is Map<String, dynamic> &&
      v.length == keys.length &&
      keys.every(v.containsKey);
  static Never _bad() =>
      throw const FormatException('Invalid research timeline');

  static QuantRoleReceipt parse(String input) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes) _bad();
    final outer = jsonDecode(input);
    if (!_keys(outer, {'body', 'sha256'})) _bad();
    final raw = outer['body'];
    if (raw is! String ||
        !_digest(outer['sha256']) ||
        sha256.convert(utf8.encode(raw)).toString() != outer['sha256'])
      _bad();
    final body = jsonDecode(raw);
    if (!_keys(body, {
          'schema',
          'scope',
          'experiment_sha256',
          'stages',
          'state',
          'roles_not_executed',
          'qualification',
          'paper_eligible',
        }) ||
        body['schema'] != 'tradelab.quant.local-role-run.v1' ||
        body['scope'] != 'local_binance_spot_development_only' ||
        !_digest(body['experiment_sha256']) ||
        body['qualification'] != false ||
        body['paper_eligible'] != false)
      _bad();
    final stages = body['stages'];
    if (stages is! List || stages.length > _steps.length) _bad();
    final parsed = <QuantRoleStep>[];
    final digests = <String>{body['experiment_sha256'] as String};
    var rejected = false;
    for (var i = 0; i < stages.length; i++) {
      final (idx, task, statuses) = _steps[i];
      final role = roles[idx];
      final stage = stages[i];
      if (rejected ||
          !_keys(stage, {'role', 'task', 'status', 'evidence_sha256'}) ||
          stage['role'] != role ||
          stage['task'] != task ||
          !statuses.contains(stage['status']) ||
          !_digest(stage['evidence_sha256']))
        _bad();
      final digest = stage['evidence_sha256'] as String;
      if (!digests.add(digest)) _bad();
      final status = stage['status'] as String;
      parsed.add((role: role, task: task, status: status, digest: digest));
      rejected = status.endsWith('REJECTED');
    }
    final state = rejected
        ? 'rejected'
        : parsed.length == _steps.length
        ? 'complete'
        : parsed.isEmpty
        ? 'not_started'
        : 'in_progress';
    final pending = roles
        .where((r) => !parsed.any((s) => s.role == r))
        .toList();
    if (body['state'] != state ||
        jsonEncode(body['roles_not_executed']) != jsonEncode(pending))
      _bad();
    return QuantRoleReceipt._(
      input,
      body['experiment_sha256'] as String,
      state,
      List.unmodifiable(parsed),
      List.unmodifiable(pending),
    );
  }
}
