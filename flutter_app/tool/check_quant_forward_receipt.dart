import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/engineering_preview/preview34_quant_forward_receipt.dart';
import '../lib/engineering_preview/preview34_quant_intent_receipt.dart';

void main(List<String> args) {
  final original = File(args[1]).readAsStringSync();
  final parent = QuantIntentReceipt.parse(File(args[0]).readAsStringSync());
  final parsed = QuantForwardReceipt.parse(original, parent);
  final expectedClosures = args.length == 3 ? int.parse(args[2]) : 1;
  if (parsed.bars != 195 ||
      parsed.closed != expectedClosures ||
      parsed.totalBars != 400) {
    throw StateError('Real diagnostic did not match witness');
  }
  for (final mutation in <void Function(Map<String, dynamic>)>[
    (d) => d['qualification'] = true,
    (d) => d['independent_holdout'] = true,
    (d) => d['paper_eligible'] = true,
    (d) => d['backtest_receipt_sha256'] = 'a' * 64,
    (d) => d['strategy_revision_sha256'] = 'a' * 64,
    (d) => d['evaluation_range'] = [206, 400],
    (d) => d['result']['closed_trades'] = 999999,
  ]) {
    final doc =
        jsonDecode(jsonDecode(original)['body']) as Map<String, dynamic>;
    mutation(doc);
    final body = jsonEncode(doc);
    try {
      QuantForwardReceipt.parse(
          jsonEncode({
            'body': body,
            'sha256': sha256.convert(utf8.encode(body)).toString(),
          }),
          parent);
    } on FormatException {
      continue;
    }
    throw StateError('Altered receipt accepted');
  }
  stdout.writeln(
      '195 diagnostic bars; $expectedClosures simulated closures; 7 altered receipts rejected');
}
