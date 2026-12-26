import 'dart:convert';
import 'dart:io';

import '../lib/engineering_preview/preview34_quant_intent_receipt.dart';

/// Parse exact bytes emitted by the owner-local Python CLI, without Flutter.
void main(List<String> args) {
  try {
    if (args.length != 1) throw const FormatException();
    final input = File(args.single).openSync();
    final String payload;
    try {
      payload = utf8.decode(input.readSync(QuantIntentReceipt.maxBytes + 1));
    } finally {
      input.closeSync();
    }
    final result = QuantIntentReceipt.parse(payload);
    stdout.writeln(
      jsonEncode({
        'status': result.status,
        'experiment_sha256': result.experiment,
        'backtest': result.backtest,
        'validation_performed': false,
        'paper_eligible': false,
      }),
    );
  } on Object {
    stderr.writeln('Invalid research receipt');
    exitCode = 2;
  }
}
