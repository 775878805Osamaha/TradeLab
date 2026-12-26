import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_cash_comparison.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_research_transport.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const gates = {
  'qualification': false,
  'holdout_read': false,
  'risk_approval': false,
  'paper_eligible': false,
  'execution_allowed': false,
  'live_order_authority': false,
};

Map<String, dynamic> reply(String state, {Object? report}) => {
  ...gates,
  'intent': 'test-job',
  'state': state,
  'cash_comparison': report,
};

Future<void> open(WidgetTester tester, PreviewCashCall call) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Preview34QuantCashComparison(
          job: 'test-job',
          experiment: 'test-experiment',
          call: call,
        ),
      ),
    ),
  );
  await tester.pump();
}

const start = Key('quant-run-cash');
const reload = Key('quant-reload-cash');
const baseline = Key('quant-cash-forward-zero');
const problem = Key('quant-cash-problem');

void main() {
  testWidgets(
    'retries explicit worker contention once and verifies the ledger',
    (tester) async {
      final calls = <String>[];
      var attempts = 0;
      await open(tester, (op, _) async {
        calls.add(op);
        if (op == 'cash_start') {
          if (++attempts == 1) {
            throw const PreviewQuantResearchError('worker_busy');
          }
          return reply('running');
        }
        if (attempts == 0) return reply('not_started');
        return reply(
          'complete',
          report: {
            ...gates,
            'schema': 'tradelab.quant.desk-cash-spot.v2',
            'experiment_sha256': 'test-experiment',
            'forward': [
              {'arm': 'zero', 'status': 'abstained'},
            ],
          },
        );
      });
      await tester.tap(find.byKey(start));
      await tester.pump();
      expect(calls, ['cash_read', 'cash_start']);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(calls, ['cash_read', 'cash_start', 'cash_start', 'cash_read']);
      expect(find.byKey(baseline), findsOneWidget);
      expect(find.byKey(problem), findsNothing);
    },
  );

  testWidgets('timeout is not retried and Start requires a fresh read', (
    tester,
  ) async {
    final calls = <String>[];
    await open(tester, (op, _) async {
      calls.add(op);
      if (op == 'cash_start') {
        throw const PreviewQuantResearchError('timeout');
      }
      return reply('not_started');
    });
    await tester.tap(find.byKey(start));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['cash_read', 'cash_start']);
    expect(find.byKey(problem), findsOneWidget);
    expect(tester.widget<PreviewAction>(find.byKey(start)).onPressed, isNull);
    expect(find.byKey(baseline), findsNothing);
    await tester.tap(find.byKey(reload));
    await tester.pump();
    expect(calls, ['cash_read', 'cash_start', 'cash_read']);
    expect(
      tester.widget<PreviewAction>(find.byKey(start)).onPressed,
      isNotNull,
    );
  });

  testWidgets('persistent contention does not spin', (tester) async {
    var attempts = 0;
    await open(tester, (op, _) async {
      if (op == 'cash_read') return reply('not_started');
      attempts++;
      throw const PreviewQuantResearchError('worker_busy');
    });
    await tester.tap(find.byKey(start));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(seconds: 2));
    expect(attempts, 2);
    expect(find.byKey(problem), findsOneWidget);
  });

  testWidgets('unconfirmed or unauthorized reports cannot publish a ledger',
      (tester) async {
    final draft = {
      ...gates,
      'schema': 'tradelab.quant.desk-cash-spot.v2',
      'experiment_sha256': 'test-experiment',
      'forward': [
        {'arm': 'zero', 'status': 'abstained'},
      ],
    };
    await open(tester, (op, _) async {
      return op == 'cash_read'
          ? reply('not_started', report: draft)
          : reply('complete', report: {...draft, 'execution_allowed': true});
    });
    expect(find.byKey(baseline), findsNothing);
    await tester.tap(find.byKey(start));
    await tester.pump();
    expect(find.byKey(baseline), findsNothing);
    expect(find.byKey(problem), findsOneWidget);
    expect(tester.widget<PreviewAction>(find.byKey(start)).onPressed, isNull);
  });

}
