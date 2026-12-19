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
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_trade_ticket.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

String _canonical(Map<String, dynamic> map) =>
    jsonEncode(SplayTreeMap<String, dynamic>.of(map));

void main() {
  final fixtures = Platform.environment['QUANT_FIXTURES'];
  final render = Platform.environment['QUANT_TICKET_RENDER'];
  String load(String file) => File('$fixtures/$file').readAsStringSync();
  final enabled =
      fixtures != null && File('$fixtures/ticket.json').existsSync();

  test('actual Python ticket is pinned, linked, and cannot gain authority', () {
    final text = load('ticket.json');
    final pin = load('ticket-pin.txt').trim();
    final backtest = QuantIntentReceipt.parse(load('intent.json'));
    final risk = QuantRiskReceipt.parse(load('risk.json'), backtest);
    final wire = jsonDecode(text) as Map<String, dynamic>;
    final body = jsonDecode(wire['body'] as String) as Map<String, dynamic>;
    final now = body['issued_at_utc_seconds'] as int;
    QuantResearchTradeTicket parse(
            String candidate, String digest, int clock) =>
        QuantResearchTradeTicket.parse(candidate,
            expectedDigest: digest, backtest: backtest, risk: risk, now: clock);
    final ticket = parse(text, pin, now);
    expect(ticket.expiresAt - ticket.issuedAt, 900);
    expect(() => parse(text, pin, now - 1), throwsFormatException);
    expect(() => parse(text, '0' * 64, now), throwsFormatException);
    expect(parse(text, pin, ticket.expiresAt).expiresAt, ticket.expiresAt);
    expect(
      parse(_canonical({...wire, 'freshness': 'expired'}), pin, now).expiresAt,
      ticket.expiresAt,
    );
    for (final change in <String, Object>{
      'paper_eligible': true,
      'execution_allowed': true,
      'live_order_authority': true,
      'proposal': {'entry': '1'},
      'backtest_receipt_sha256': 'e' * 64,
      'risk_review_sha256': 'a' * 64,
      'experiment_sha256': 'f' * 64,
      'strategy_revision_sha256': 'c' * 64,
      'engine_sha256': 'd' * 64,
      'historical_market_sha256': 'b' * 64,
      'expires_at_utc_seconds': now + 901,
      'confirmed_closed_trades': 3,
      'new_field': true,
    }.entries) {
      final raw = _canonical({...body, change.key: change.value});
      final newPin = sha256.convert(utf8.encode(raw)).toString();
      final forged = _canonical({...wire, 'body': raw, 'sha256': newPin});
      expect(() => parse(forged, pin, now), throwsFormatException);
      expect(() => parse(forged, newPin, now), throwsFormatException);
    }
  }, skip: !enabled);

  for (final language in ['ar', 'en']) {
    testWidgets('$language ticket audit binds current risk and stays ephemeral',
        (tester) async {
      final ar = language == 'ar';
      final backtest = QuantIntentReceipt.parse(load('intent.json'));
      final oldRisk = load('risk.json');
      final wire = load('ticket.json');
      final pin = load('ticket-pin.txt').trim();
      final epoch = (jsonDecode(jsonDecode(wire)['body'])
          as Map<String, dynamic>)['issued_at_utc_seconds'] as int;
      final expired =
          DateTime.now().millisecondsSinceEpoch ~/ 1000 >= epoch + 900;
      FlutterSecureStorage.setMockInitialValues(
          {QuantRiskScreen.storageKey: oldRisk});
      const storage = FlutterSecureStorage();
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 940);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (render != null) {
        await tester.runAsync(() async {
          for (final pair in [
            ('TicketArabic', 'QUANT_AR_FONT'),
            ('TicketLatin', 'QUANT_EN_FONT'),
            ('MaterialIcons', 'QUANT_ICON_FONT'),
          ]) {
            final data = File(Platform.environment[pair.$2]!).readAsBytesSync();
            final loader = FontLoader(pair.$1)
              ..addFont(Future.value(ByteData.sublistView(data)));
            await loader.load();
          }
        });
      }
      const frame = Key('quant-ticket-render');
      final theme = preview34Theme(
        ar ? Brightness.dark : Brightness.light,
        fontFamily: render == null
            ? null
            : ar
                ? 'TicketArabic'
                : 'TicketLatin',
        fontFamilyFallback:
            render == null ? null : const ['TicketLatin', 'TicketArabic'],
      );
      await tester.pumpWidget(RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(language),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: theme,
          home: QuantRiskScreen(backtest: backtest, storage: storage),
        ),
      ));
      await tester.pumpAndSettle();
      Finder key(String name) => find.byKey(Key('quant-$name'));
      final diagnostics = key('risk-diagnostics');
      final heading = key('ticket-heading');
      final blocked = key('ticket-blocked');
      final supplied = key('ticket-paste');
      final pinField = key('ticket-pin');
      final check = key('ticket-check');
      expect(heading, findsNothing);
      await tester.ensureVisible(diagnostics);
      await tester.tap(diagnostics);
      await tester.pumpAndSettle();
      await tester.ensureVisible(pinField);
      await tester.enterText(pinField, '0' * 64);
      await tester.ensureVisible(supplied);
      await tester.enterText(supplied, wire);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(key('ticket-error'), findsOneWidget);
      expect(blocked, findsNothing);
      await tester.ensureVisible(pinField);
      await tester.enterText(pinField, pin);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      await tester.ensureVisible(blocked);
      expect(blocked, findsOneWidget);
      final expiry = tester.widget<Text>(key('ticket-expiry')).data!;
      expect(
          expiry,
          ar
              ? (expired ? contains('انتهت النافذة') : contains('لم تنتهِ'))
              : (expired
                  ? contains('window expired')
                  : contains('window not expired')));
      expect(await storage.read(key: QuantRiskScreen.storageKey), oldRisk);
      if (render != null) {
        await tester.pumpAndSettle();
        final boundary =
            tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$render/research-ticket-$language-Linux.png')
                .writeAsBytesSync(data.buffer
                    .asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      await tester.ensureVisible(diagnostics);
      await tester.tap(diagnostics);
      await tester.pumpAndSettle();
      expect(blocked, findsNothing);
      expect(supplied, findsNothing);
      await tester.tap(diagnostics);
      await tester.pumpAndSettle();
      await tester.ensureVisible(pinField);
      expect(tester.widget<TextField>(pinField).controller!.text, isEmpty);
      expect(blocked, findsNothing);
    }, skip: !enabled);
  }
}
