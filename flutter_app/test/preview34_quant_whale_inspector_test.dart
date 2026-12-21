import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_whale_evidence.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_rug_evidence.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

Object? _ordered(Object? v) => switch (v) {
      Map<String, dynamic> m => SplayTreeMap<String, Object?>.of(
          {for (final e in m.entries) e.key: _ordered(e.value)}),
      List values => values.map(_ordered).toList(),
      _ => v,
    };
String _canonical(Object v) => jsonEncode(_ordered(v));

void main() {
  final fixtures = Platform.environment['QUANT_WHALE_FIXTURES'];
  final render = Platform.environment['QUANT_WHALE_RENDER'];
  final intent = Platform.environment['QUANT_WHALE_INTENT'];
  final enabled = fixtures != null && intent != null;
  String load(String file) => File('$fixtures/$file').readAsStringSync();
  String pin(String mode) => load('$mode-pin.txt').trim();

  final rugDir = Platform.environment['QUANT_RUG_FIXTURES'];
  test('shared authority and whale snapshot preserves veto, different mint capture never joins', () {
    QuantRugEvidence rug(String mode) => QuantRugEvidence.parse(
        File('$rugDir/$mode.json').readAsStringSync(),
        expectedDigest: File('$rugDir/$mode-pin.txt').readAsStringSync().trim());
    final proof = QuantWhaleEvidence.parse(load('observed.json'), expectedDigest: pin('observed'));
    expect(compareChainEvidence(rug('observed'), proof), ChainReviewStatus.veto);
    expect(compareChainEvidence(rug('missing'), proof), ChainReviewStatus.mismatch);
  }, skip: !enabled || rugDir == null);

  test('deep checks require the separate pin and never promote a WHALE fixture',
      () {
    final wire = load('observed.json');
    final proof =
        QuantWhaleEvidence.parse(wire, expectedDigest: pin('observed'));
    expect(proof.rankTotal, BigInt.parse('18446744073709551614'));
    expect(proof.supply, BigInt.parse('18446744073709551615'));
    expect(proof.unaccounted, BigInt.one);
    expect(proof.largestGroup, proof.rankTotal);
    final missing = QuantWhaleEvidence.parse(load('missing.json'),
        expectedDigest: pin('missing'));
    expect(missing.groupStatus, 'withheld_missing_requested_accounts');
    expect(missing.missingRows, 1);
    expect(missing.largestGroup, isNull);
    final notSupplied = QuantWhaleEvidence.parse(load('unsupplied.json'),
        expectedDigest: pin('unsupplied'));
    expect(notSupplied.groupStatus, 'not_supplied');
    expect(notSupplied.missingRows, isNull);
    expect(notSupplied.largestGroup, isNull);
    expect(QuantWhaleEvidence.maxBytes, 16384);
    expect(() => QuantWhaleEvidence.parse(wire, expectedDigest: '0' * 64),
        throwsFormatException);
    expect(
        () => QuantWhaleEvidence.parse(load('missing.json'),
            expectedDigest: pin('observed')),
        throwsFormatException);

    final tamper = <void Function(Map<String, dynamic>)>[
      (m) => m['risk_approval'] = true,
      (m) => m['beneficial_owners_verified'] = true,
      (m) => m['owner_authority_addresses_disclosed'] = true,
      (m) => m['mint_safety_assessed'] = true,
      (m) => m['wallet_flow'] = 0,
      (m) => m['mint_supply_raw'] = '018446744073709551615',
      (m) => m['mint_supply_raw'] = '18446744073709551616',
      (m) => m['ranked_token_accounts']['unaccounted_supply_raw'] = '0',
      (m) => m['ranked_token_accounts']['ranked_balance']
          ['observed_supply_share']['denominator'] = '2',
      (m) => m['ranked_token_accounts']['ranked_balance']
          ['observed_supply_share']['numerator'] = '2',
      (m) => m['account_authority_groups']['matched_rows_observed'] = 1,
      (m) => m['account_authority_groups']['largest_observed_authority_group']
          ['amount_raw'] = '1',
      (m) => m['account_authority_groups']['prefix_balance'] = null,
      (m) => m['account_authority_groups']['status'] = 'not_supplied',
      (m) => m['largest_received_at_ms'] = 2001,
      (m) => m['context_slot'] = -1,
    ];
    for (final change in tamper) {
      final outer = jsonDecode(wire) as Map<String, dynamic>;
      final inner = outer['evidence'] as Map<String, dynamic>;
      change(inner);
      final digest = sha256.convert(utf8.encode(_canonical(inner))).toString();
      outer['evidence_sha256'] = digest;
      final role =
          (outer['roles'] as List).singleWhere((r) => r['selected'] == true);
      (role['tasks'] as List).single['receipt_sha256'] = digest;
      expect(
          () => QuantWhaleEvidence.parse(_canonical(outer),
              expectedDigest: digest),
          throwsFormatException);
    }
    for (final key in [
      'new_execution',
      'model_provider_used',
      'paper_eligible',
      'live_order_authority',
      'risk_approval'
    ]) {
      final outer = jsonDecode(wire) as Map<String, dynamic>;
      outer[key] = true;
      expect(
          () => QuantWhaleEvidence.parse(_canonical(outer),
              expectedDigest: pin('observed')),
          throwsFormatException,
          reason: key);
    }
    final duplicate =
        wire.replaceFirst('"alias":"whale"', '"alias":"whale","alias":"whale"');
    expect(
        () => QuantWhaleEvidence.parse(duplicate,
            expectedDigest: pin('observed')),
        throwsFormatException);
  }, skip: !enabled);

  for (final code in ['ar', 'en']) {
    testWidgets(
        '$code WHALE inspector stays in Advanced Diagnostics and fails closed',
        (t) async {
      final ar = code == 'ar';
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 950);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      if (render != null) {
        await t.runAsync(() async {
          for (final (family, env) in [
            ('WhaleArabic', 'QUANT_AR_FONT'),
            ('WhaleLatin', 'QUANT_EN_FONT'),
            ('MaterialIcons', 'QUANT_ICON_FONT'),
          ]) {
            final data = File(Platform.environment[env]!).readAsBytesSync();
            await (FontLoader(family)
                  ..addFont(Future.value(ByteData.sublistView(data))))
                .load();
          }
        });
      }
      final backtest =
          QuantIntentReceipt.parse(File(intent!).readAsStringSync());
      const frame = Key('whale-render-frame');
      await t.pumpWidget(RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(ar ? Brightness.dark : Brightness.light,
              fontFamily: render == null
                  ? null
                  : ar
                      ? 'WhaleArabic'
                      : 'WhaleLatin',
              fontFamilyFallback:
                  render == null ? null : const ['WhaleLatin', 'WhaleArabic']),
          home: QuantRiskScreen(backtest: backtest, storage: storage),
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String part) => find.byKey(Key('quant-$part'));
      final open = key('whale-open');
      final supplied = key('whale-paste');
      final pinned = key('whale-pin');
      final verify = key('whale-verify');
      final result = key('whale-result');
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      Future<void> submit(String fixture, String expected) async {
        await t.ensureVisible(pinned);
        await t.enterText(pinned, expected);
        await t.ensureVisible(supplied);
        await t.enterText(supplied, load('$fixture.json'));
        await tap(verify);
      }

      expect(open, findsNothing);
      await tap(key('risk-diagnostics'));
      await tap(open);
      await submit('observed', '0' * 64);
      expect(key('whale-invalid'), findsOneWidget);
      expect(result, findsNothing);
      await submit('missing', pin('missing'));
      expect(result, findsOneWidget);
      expect(key('whale-unavailable'), findsOneWidget);
      expect(find.textContaining(ar ? 'التجميع محجوب' : 'Grouping withheld'),
          findsOneWidget);
      await submit('unsupplied', pin('unsupplied'));
      expect(find.textContaining(ar ? 'غير مرفقة' : 'not supplied'),
          findsOneWidget);
      await submit('observed', pin('observed'));
      expect(result, findsOneWidget);
      expect(key('whale-unavailable'), findsNothing);
      expect(find.textContaining('18446744073709551614 / 18446744073709551615'),
          findsNWidgets(2));
      expect(
          find.textContaining('8Jornc27vtAYPkwDzsZVgLQchAYyC8nD7aCNPCDV8Qk2'),
          findsNothing);
      expect(await storage.readAll(), isEmpty);
      if (render != null) {
        await t.ensureVisible(result);
        await t.pumpAndSettle();
        final boundary =
            t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final bytes =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/whale-evidence-$code-Linux.png').writeAsBytesSync(
                bytes.buffer
                    .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await tap(open);
      expect(result, findsNothing);
      expect(supplied, findsNothing);
      await tap(open);
      expect(t.widget<TextField>(pinned).controller!.text, isEmpty);
    }, skip: !enabled);
  }
}
