import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_screen.dart';

import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';

String fixture({bool paperEligible = false}) {
  final pin = 'f' * 64;
  final body = jsonEncode({
    'schema': 'tradelab.quant.intent-backtest.v1',
    'scope': 'local_binance_spot_development_only',
    'experiment_sha256': pin,
    'strategy_revision_sha256': pin,
    'development_plan_sha256': pin,
    'development_data_sha256': pin,
    'engine_sha256': pin,
    'status': 'BACKTESTED',
    'executed': true,
    'validation_performed': false,
    'paper_eligible': paperEligible,
    'compile': {
      'outcome': 'accepted',
      'script_kind': 'strategy',
      'diagnostics': [],
    },
    'backtest': {
      'bars': 400,
      'fills': 0,
      'closed_trades': 0,
      'source_sha256': pin,
      'input_sha256': pin,
      'market_sha256': pin,
      'strategy_sha256': pin,
      'final_equity': '100.125',
      'final_net_profit': '0',
      'final_open_profit': '0',
      'max_drawdown': '0',
    },
  });
  return jsonEncode({
    'body': body,
    'sha256': sha256.convert(utf8.encode(body)).toString(),
  });
}

void main() {
  test('accepts exact decimals, rejects rehashed paper eligibility', () {
    expect(
      QuantIntentReceipt.parse(fixture()).backtest!['final_equity'],
      '100.125',
    );
    expect(
      () => QuantIntentReceipt.parse(fixture(paperEligible: true)),
      throwsFormatException,
    );
  });

  testWidgets(
    'explicit save survives remount and invalid replacement preserves prior bytes',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const storage = FlutterSecureStorage();
      const key = Preview34QuantIntentScreen.storageKey;
      Future<void> open() async {
        await tester.pumpWidget(
          const MaterialApp(home: Preview34QuantIntentScreen()),
        );
        await tester.pumpAndSettle();
      }

      await open();
      final input = find.byKey(const Key('quant-intent-paste'));
      final save = find.byKey(const Key('quant-intent-save'));
      await tester.enterText(input, fixture());
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await storage.read(key: key), fixture());
      await tester.enterText(input, fixture(paperEligible: true));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await storage.read(key: key), fixture());
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(find.byKey(const Key('quant-intent-status')), findsOneWidget);
    },
  );
  testWidgets('agent timeline saves independently and survives remount',
      (tester) async {
    const storage = FlutterSecureStorage();
    const key = Preview34QuantIntentScreen.timelineKey;
    FlutterSecureStorage.setMockInitialValues(
        {Preview34QuantIntentScreen.storageKey: fixture()});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final body = jsonEncode({
      'schema': 'tradelab.quant.local-role-run.v1',
      'scope': 'local_binance_spot_development_only',
      'experiment_sha256': 'f' * 64,
      'state': 'in_progress',
      'stages': [
        {
          'role': 'chief_of_staff',
          'task': 'verify_intent',
          'status': 'accepted',
          'evidence_sha256': 'a' * 64
        }
      ],
      'roles_not_executed': [
        'market_scout',
        'strategy_researcher',
        'independent_validator',
        'portfolio_manager',
        'risk_officer',
        'execution_trader'
      ],
      'qualification': false,
      'paper_eligible': false,
    });
    final wire = jsonEncode(
        {'body': body, 'sha256': sha256.convert(utf8.encode(body)).toString()});
    Future<void> open() async {
      await tester
          .pumpWidget(const MaterialApp(home: Preview34QuantIntentScreen()));
      await tester.pumpAndSettle();
    }

    await open();
    final input = find.byKey(const Key('quant-intent-paste'));
    final save = find.byKey(const Key('quant-timeline-save'));
    for (final payload in [wire, fixture()]) {
      await tester.enterText(input, payload);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await storage.read(key: key), wire);
      expect(await storage.read(key: Preview34QuantIntentScreen.storageKey),
          fixture());
    }
    await tester.pumpWidget(const SizedBox());
    await open();
    await tester.scrollUntilVisible(
      find.byKey(const Key('quant-timeline-heading')),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.byKey(const Key('quant-timeline-heading')), findsOneWidget);
  });
  testWidgets('risk report matches its saved backtest and survives reopen', (tester) async {
    final backtest = QuantIntentReceipt.parse(fixture());
    const storage = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({
      Preview34QuantIntentScreen.storageKey: fixture(),
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    String wire({bool forged = false}) {
      final doc = jsonEncode({
        'schema': 'tradelab.quant.intent-risk-review.v1',
        'experiment_sha256': backtest.experiment,
        'backtest_receipt_sha256': forged ? '0' * 64 : backtest.digest,
        'backtest_status': backtest.status,
        'closed_trades': 0,
        'minimum_trades': 5,
        'reason_codes': ['development_only_no_independent_validation', 'insufficient_trades'],
        'not_assessed': ['return_fraction', 'drawdown_fraction', 'profit_factor',
          'monthly_trade_count', 'execution_risk_limits'],
        'risk_approval': false,
        'paper_eligible': false,
      });
      return jsonEncode({'body': doc, 'sha256': sha256.convert(utf8.encode(doc)).toString()});
    }
    await tester.pumpWidget(const MaterialApp(home: Preview34QuantIntentScreen()));
    await tester.pumpAndSettle();
    Future<void> open() async {
      await tester.tap(find.byKey(const Key('quant-risk-open')));
      await tester.pumpAndSettle();
    }
    await open();
    final save = find.byKey(const Key('quant-risk-save'));
    final input = find.byKey(const Key('quant-risk-paste'));
    for (final forged in [false, true]) {
      await tester.enterText(input, wire(forged: forged));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await storage.read(key: QuantRiskScreen.storageKey), wire());
    }
    expect(find.byKey(const Key('quant-risk-error')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open();
    expect(find.byKey(const Key('quant-risk-reasons')), findsOneWidget);
  });

}
