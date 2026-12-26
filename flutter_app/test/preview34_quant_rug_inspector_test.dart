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
  final fixtures = Platform.environment['QUANT_RUG_FIXTURES'];
  final render = Platform.environment['QUANT_RUG_RENDER'];
  final intent = Platform.environment['QUANT_RUG_INTENT'];
  final enabled = fixtures != null && intent != null;
  String load(String file) => File('$fixtures/$file').readAsStringSync();
  String pin(String mode) => load('$mode-pin.txt').trim();

  test('deep checks require the separate pin and never promote a RUG fixture',
      () {
    final wire = load('observed.json');
    final proof = QuantRugEvidence.parse(wire, expectedDigest: pin('observed'));
    expect(proof.mintAuthority.state, RugAuthorityState.observedAbsent);
    expect(proof.freezeAuthority.state, RugAuthorityState.observedPresent);
    expect(proof.freezeAuthority.address, isNotEmpty);
    expect(proof.mint, isNotEmpty);
    final missing = QuantRugEvidence.parse(load('missing.json'),
        expectedDigest: pin('missing'));
    expect(missing.mintStatus, 'account_missing');
    expect(missing.mintAuthority.state, RugAuthorityState.unknown);
    expect(missing.freezeAuthority.state, RugAuthorityState.unknown);
    expect(QuantRugEvidence.maxBytes, 16384);
    expect(() => QuantRugEvidence.parse(wire, expectedDigest: '0' * 64),
        throwsFormatException);
    expect(
        () => QuantRugEvidence.parse(load('missing.json'),
            expectedDigest: pin('observed')),
        throwsFormatException);

    for (final forged in <String, Object>{
      'risk_approval': true,
      'qualification': true,
      'paper_eligible': true,
      'live_order_authority': true,
      'execution_allowed': true,
      'finality_attested': true,
      'unknown_reasons': <String>[],
      'mint': '',
      'mint_status': 'stale',
      'extra': 'field',
    }.entries) {
      final outer = jsonDecode(wire) as Map<String, dynamic>;
      final inner = outer['evidence'] as Map<String, dynamic>;
      inner[forged.key] = forged.value;
      final digest = sha256.convert(utf8.encode(_canonical(inner))).toString();
      outer['evidence_sha256'] = digest;
      final role = (outer['roles'] as List).last as Map<String, dynamic>;
      (role['tasks'] as List).single['receipt_sha256'] = digest;
      expect(
          () =>
              QuantRugEvidence.parse(_canonical(outer), expectedDigest: digest),
          throwsFormatException,
          reason: forged.key);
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
          () => QuantRugEvidence.parse(_canonical(outer),
              expectedDigest: pin('observed')),
          throwsFormatException,
          reason: key);
    }
    final duplicate =
        wire.replaceFirst('"alias":"rug"', '"alias":"rug","alias":"rug"');
    expect(
        () =>
            QuantRugEvidence.parse(duplicate, expectedDigest: pin('observed')),
        throwsFormatException);
  }, skip: !enabled);

  for (final code in ['ar', 'en']) {
    testWidgets(
        '$code RUG inspector stays in Advanced Diagnostics and fails closed',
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
            ('RugArabic', 'QUANT_AR_FONT'),
            ('RugLatin', 'QUANT_EN_FONT'),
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
      const frame = Key('rug-render-frame');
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
                      ? 'RugArabic'
                      : 'RugLatin',
              fontFamilyFallback:
                  render == null ? null : const ['RugLatin', 'RugArabic']),
          home: QuantRiskScreen(backtest: backtest, storage: storage),
        ),
      ));
      await t.pumpAndSettle();
      Finder key(String part) => find.byKey(Key('quant-$part'));
      final open = key('rug-open');
      final supplied = key('rug-paste');
      final pinned = key('rug-pin');
      final verify = key('rug-verify');
      final result = key('rug-result');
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
      expect(key('rug-invalid'), findsOneWidget);
      expect(result, findsNothing);
      await submit('missing', pin('missing'));
      expect(result, findsOneWidget);
      expect(
          find.textContaining(ar ? 'غير معروفة' : 'Unknown'), findsNWidgets(2));
      await submit('observed', pin('observed'));
      expect(result, findsOneWidget);
      expect(find.textContaining(ar ? 'مرصودة: موجودة' : 'Observed present'),
          findsOneWidget);
      expect(find.textContaining(ar ? 'مرصودة: غير موجودة' : 'Observed absent'),
          findsOneWidget);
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
            File('$render/rug-evidence-$code-Linux.png').writeAsBytesSync(bytes
                .buffer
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
