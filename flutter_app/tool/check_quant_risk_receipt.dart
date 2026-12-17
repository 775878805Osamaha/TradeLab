import 'dart:convert';
import 'dart:io';
import '../lib/engineering_preview/preview34_quant_intent_receipt.dart';
import '../lib/engineering_preview/preview34_quant_risk_receipt.dart';

void main(List<String> args) {
  try {
    final backtest = QuantIntentReceipt.parse(File(args[0]).readAsStringSync());
    final risk =
        QuantRiskReceipt.parse(File(args[1]).readAsStringSync(), backtest);
    stdout.writeln(jsonEncode({
      'closed_trades': risk.closedTrades,
      'minimum_trades': risk.minimumTrades,
      'reason_codes': risk.reasons,
    }));
  } on FormatException {
    exitCode = 1;
  }
}
