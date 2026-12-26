import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_cash_comparison.dart';

final hash = List.filled(64, 'a').join();
const flags = {
  'qualification': false,
  'holdout_read': false,
  'risk_approval': false,
  'paper_eligible': false,
  'execution_allowed': false,
  'live_order_authority': false,
};

Map<String, dynamic> response() => {
  ...flags,
  'state': 'complete',
  'intent': 'job',
  'cash_comparison': {
    ...flags,
    'schema': 'tradelab.quant.desk-cash-spot.v2',
    'scope': 'owner_local_development_comparison_only',
    'experiment_sha256': hash,
    for (final key in [
      'development_data_sha256',
      'pine_engine_sha256',
      'signal_sha256',
      'cash_model_sha256',
      'terms_sha256',
    ])
      key: hash,
    'private_strategy_source': 'must not export',
    'forward': [
      for (final arm in ['zero', 'single', 'multi'])
        {
          'arm': arm,
          'status': arm == 'multi' ? 'abstained' : 'simulated',
          'ledger_sha256': hash,
        },
    ],
    'engines': {'pine': 'signal_executed', 'freqtrade': 'not_run'},
  },
};

void main() {
  test(
    'export checksum covers exact payload; omissions and refusals persist',
    () {
      final envelope = jsonDecode(
        previewCashReportExport(response(), job: 'job', experiment: hash),
      );
      final payload = envelope['payload_utf8'] as String;
      expect(
        sha256.convert(utf8.encode(payload)).toString(),
        envelope['payload_sha256'],
      );
      expect(
        sha256.convert(utf8.encode('$payload ')).toString(),
        isNot(envelope['payload_sha256']),
      );
      final decoded = jsonDecode(payload);
      expect(decoded['engines']['freqtrade'], 'not_run');
      expect(decoded['forward'].last['status'], 'abstained');
      expect(decoded['execution_allowed'], false);
      expect(decoded.containsKey('private_strategy_source'), false);
    },
  );

  test('does not export wrong identity, duplicated arm or permission', () {
    final wrongIdentity = response()..['intent'] = 'stale';
    final granted = response()..['execution_allowed'] = true;
    final duplicate = response();
    duplicate['cash_comparison']['forward'][2]['arm'] = 'zero';
    for (final input in [wrongIdentity, granted, duplicate]) {
      expect(
        () => previewCashReportExport(input, job: 'job', experiment: hash),
        throwsFormatException,
      );
    }
  });

  testWidgets('a fresh, valid completed report is copied from the workspace', (
    tester,
  ) async {
    String? copied;
    var reads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Preview34QuantCashComparison(
            experiment: hash,
            job: 'job',
            call: (op, _) async {
              expect(op, 'cash_read');
              reads++;
              if (reads == 2) return response()..['intent'] = 'stale';
              return response();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('quant-cash-export'));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(copied, isNull);
    expect(find.text('Could not copy the research report.'), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(reads, 3);
    expect(jsonDecode(copied!)['schema'], 'tradelab.research-export.v1');
  });
}
