import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_cash_comparison.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  testWidgets('Linux cash ledger shows only matching host QuantStats evidence',
      (tester) async {
    const flags = {
      'qualification': false,
      'holdout_read': false,
      'risk_approval': false,
      'paper_eligible': false,
      'execution_allowed': false,
      'live_order_authority': false,
    };
    const intent = 'job';
    const experiment = 'experiment';
    const ledger = 'ledger';
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      theme: preview34Theme(Brightness.light),
      home: Scaffold(
        body: Preview34QuantCashComparison(
          experiment: experiment,
          job: intent,
          call: (op, args) async {
            if (op == 'cash_read') {
              return {
                ...flags,
                'intent': intent,
                'state': 'complete',
                'cash_comparison': {
                  ...flags,
                  'schema': 'tradelab.quant.desk-cash-spot.v2',
                  'experiment_sha256': experiment,
                  'forward': [
                    {
                      'arm': 'zero',
                      'bars': 155,
                      'ledger_sha256': ledger,
                      'status': 'simulated',
                    }
                  ],
                }
              };
            }
            if (op == 'cash_ledger') {
              return {
                ...flags,
                'scope': 'owner_local_development_comparison_only',
                'intent': intent,
                'experiment_sha256': experiment,
                ...args,
                'total': 0,
                'rows': [],
              };
            }
            expect(op, 'cash_performance');
            expect(args, {'arm': 'zero'});
            calls++;
            if (calls == 1) {
              return {
                ...flags,
                'host_only': true,
                'intent': intent,
                'experiment_sha256': experiment,
                'ledger_sha256': 'wrong-ledger',
                'arm': 'zero',
                'status': 'verified',
              };
            }
            return {
              ...flags,
              'host_only': true,
              'intent': intent,
              'experiment_sha256': experiment,
              'ledger_sha256': ledger,
              'arm': 'zero',
              'status': 'verified',
              'source_sha256': ledger,
              'scope': 'same_equity_metrics_only_not_execution_parity',
              'reference': 'QuantStats 0.0.86',
              'bars': 155,
              'metrics': {'annual_sharpe': 1.2, 'annual_sortino': 0.8},
            };
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quant-cash-forward-zero')));
    await tester.pumpAndSettle();
    final verify = find.byKey(const Key('quant-cash-verify-performance'));
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(find.text('Could not verify the ledger.'), findsOneWidget);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(find.text('Equity-curve metrics matched; this is not execution parity.'),
        findsOneWidget);
    expect(calls, 2);
  }, skip: !Platform.isLinux);
}
