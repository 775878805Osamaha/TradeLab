import 'dart:convert';
import 'dart:io';
import '../lib/engineering_preview/preview34_quant_role_receipt.dart';

void main(List<String> args) {
  final receipt = QuantRoleReceipt.parse(File(args.single).readAsStringSync());
  stdout.writeln(jsonEncode({
    'experiment_sha256': receipt.experiment,
    'state': receipt.state,
    'roles_not_executed': receipt.pending,
    'stages': receipt.stages
        .map((s) => {
              'role': s.role,
              'task': s.task,
              'status': s.status,
              'evidence_sha256': s.digest,
            })
        .toList(),
  }));
}
