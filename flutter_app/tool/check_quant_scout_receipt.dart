import 'dart:convert';
import 'dart:io';

import '../lib/engineering_preview/preview34_quant_intent_receipt.dart';
import '../lib/engineering_preview/preview34_quant_role_receipt.dart';
import '../lib/engineering_preview/preview34_quant_scout_receipt.dart';

void main(List<String> args) {
  try {
    String file(int index) => File(args[index]).readAsStringSync();
    final report = QuantScoutReceipt.parse(file(0),
        QuantIntentReceipt.parse(file(1)), QuantRoleReceipt.parse(file(2)));
    stdout.writeln(jsonEncode({
      'symbol': report.symbol,
      'timeframe': report.frame,
      'metrics': report.metrics,
    }));
  } on FormatException {
    exitCode = 1;
  }
}
