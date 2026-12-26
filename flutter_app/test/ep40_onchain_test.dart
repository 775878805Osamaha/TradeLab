import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_rug_evidence.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_whale_evidence.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_whale_inspector.dart';
import 'package:tradelab_flutter/widgets/trade_design_system.dart';

typedef _Projection = ({String wire, String pin});
typedef _Change = void Function(Map<String, dynamic> evidence);

/// Change only existing, sorted projection fields. Re-pin both receipts so
/// rejection exercises provenance checks after the individual digest matches.
_Projection _changed(_Projection sample, _Change change) {
  final outer = jsonDecode(sample.wire) as Map<String, dynamic>;
  final inner = outer['evidence'] as Map<String, dynamic>;
  change(inner);
  final pin = sha256.convert(utf8.encode(jsonEncode(inner))).toString();
  outer['evidence_sha256'] = pin;
  final role = (outer['roles'] as List).singleWhere((r) => r['selected'] == true);
  (role['tasks'] as List).single['receipt_sha256'] = pin;
  return (wire: jsonEncode(outer), pin: pin);
}

void main() {
  late Directory fixtures;
  // Exercise the existing synthetic CLI adapters on the host. No captured
  // RPC payload, Python process or fixture is bundled with the Flutter app.
  setUpAll(() {
    fixtures = Directory.systemTemp.createTempSync('ep40-onchain-');
    for (final alias in ['rug', 'whale']) {
      final exported = Process.runSync(
        Platform.isWindows ? 'python' : 'python3',
        ['-B', '../scripts/export_${alias}_visual_fixture.py',
          '${fixtures.path}/$alias'],
        environment: const {'PYTHONDONTWRITEBYTECODE': '1'},
      );
      expect(exported.exitCode, 0, reason: 'Synthetic $alias CLI fixture');
    }
  });
  tearDownAll(() => fixtures.deleteSync(recursive: true));

  _Projection read(String alias, [String name = 'observed']) {
    final path = '${fixtures.path}/$alias/$name';
    return (
      wire: File('$path.json').readAsStringSync(),
      pin: File('$path-pin.txt').readAsStringSync().trim(),
    );
  }

  QuantRugEvidence rug(_Projection p) =>
      QuantRugEvidence.parse(p.wire, expectedDigest: p.pin);
  QuantWhaleEvidence whale(_Projection p) =>
      QuantWhaleEvidence.parse(p.wire, expectedDigest: p.pin);

  test('Common mint and clock require matching ranks and account lineage', () {
    final r = read('rug');
    final w = whale(read('whale'));
    final absent = whale(read('whale', 'unsupplied'));
    final missing = whale(read('whale', 'missing'));
    expect(compareChainEvidence(rug(r), w), ChainReviewStatus.veto);
    for (final other in [absent, missing]) {
      expect(other.capture, w.capture);
      expect(other.largestPin, w.largestPin);
      expect(compareChainEvidence(rug(r), other), ChainReviewStatus.mismatch);
    }
    for (final change in <_Change>[
      (m) => m['observational_context'] = null,
      (m) => m['observational_context']['largest_capture_sha256'] = 'b' * 64,
      (m) => m['observational_context']['accounts_capture_sha256'] = 'c' * 64,
      (m) => m['observational_context']['status'] =
          'partial_missing_requested_accounts',
    ]) {
      final other = rug(_changed(r, change));
      expect(other.capture, w.capture);
      expect(compareChainEvidence(other, w), ChainReviewStatus.mismatch);
    }
    for (final (other, status) in [
      (missing, 'partial_missing_requested_accounts'),
      (absent, 'observed_same_slot_largest_token_accounts'),
    ]) {
      final paired = rug(_changed(r, (m) {
        m['observational_context']['status'] = status;
        m['observational_context']['accounts_capture_sha256'] = other.accountsPin;
      }));
      expect(compareChainEvidence(paired, other), ChainReviewStatus.veto);
    }
  });

  test('Separate capture kinds cannot reuse the same fingerprint', () {
    expect(
      () => rug(_changed(read('rug'), (m) {
        m['observational_context']['largest_capture_sha256'] =
            m['mint_capture_sha256'];
      })),
      throwsFormatException,
    );
    expect(
      () => whale(_changed(read('whale'), (m) {
        m['account_authority_groups']['capture_sha256'] =
            m['largest_capture_sha256'];
      })),
      throwsFormatException,
    );
  });

  test('Age includes the oldest optional capture, with an inclusive cutoff', () {
    final sample = read('whale');
    final proof = whale(_changed(sample, (m) {
      m['mint_received_at_ms'] = 1500;
      m['largest_received_at_ms'] = 1600;
      m['account_authority_groups']['received_at_ms'] = 1200;
    }));
    expect(proof.oldestAgeAtEvaluationMs, 800);
    expect(proof.ageAtInspection(1999), WhaleInspectionAge.evaluationAhead);
    expect(proof.ageAtInspection(2200), WhaleInspectionAge.withinWindow);
    expect(proof.ageAtInspection(2201), WhaleInspectionAge.historical);
    for (final time in [999, 2001]) {
      expect(
        () => whale(_changed(sample, (m) =>
            m['account_authority_groups']['received_at_ms'] = time)),
        throwsFormatException,
      );
    }
  });

  for (final code in ['ar', 'en']) {
    testWidgets('$code inspection labels historical data and clears on edit',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 1150);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(MaterialApp(
        locale: Locale(code),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(
          body: SingleChildScrollView(child: QuantWhaleInspector()),
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String name) => find.byKey(Key('quant-whale-$name'));
      await t.tap(key('open'));
      await t.pumpAndSettle();
      final sample = read('whale');
      await t.enterText(key('pin'), sample.pin);
      await t.enterText(key('paste'), sample.wire);
      await t.ensureVisible(key('verify'));
      await t.tap(key('verify'));
      await t.pumpAndSettle();
      expect(key('age'), findsOneWidget);
      expect(find.textContaining(code == 'ar' ? 'لقطة تاريخية' : 'Historical capture'),
          findsOneWidget);
      expect(t.widget<WorkbenchUtcStamp>(find.byType(WorkbenchUtcStamp)).utc,
          '1970-01-01T00:00:02.000Z');
      expect(find.textContaining(sample.pin), findsNothing);
      await t.ensureVisible(key('pin'));
      await t.enterText(key('pin'), 'a');
      await t.pumpAndSettle();
      expect(key('age'), findsNothing);
      expect(key('result'), findsNothing);
    });
  }
}
