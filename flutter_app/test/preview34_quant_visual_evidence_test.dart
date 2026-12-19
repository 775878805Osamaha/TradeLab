import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_forward_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_role_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_scout_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';

void main() {
  final fixtures = Platform.environment['QUANT_FIXTURES'];
  final render = Platform.environment['QUANT_RENDER'];
  for (final code in ['ar', 'en']) {
    testWidgets('Scout imports, reopens and isolates actual evidence in $code',
        (tester) async {
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      String replay(String name) =>
          File('$fixtures/$name.json').readAsStringSync();
      final timeline = QuantRoleReceipt.parse(replay('timeline'));
      final intent = QuantIntentReceipt.parse(replay('intent'));
      final other = QuantIntentReceipt.parse(replay('different-intent'));
      expect(other.experiment, isNot(intent.experiment));
      final wire = replay('scout');
      Future<void> open(QuantIntentReceipt receipt) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(MaterialApp(
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: QuantScoutScreen(
              backtest: receipt, timeline: timeline, storage: storage),
        ));
        await tester.pumpAndSettle();
      }

      await open(intent);
      final input = find.byKey(const Key('quant-scout-paste'));
      final save = find.byKey(const Key('quant-scout-save'));
      final diagnostics = find.byKey(const Key('quant-scout-diagnostics'));
      Future<void> openDiagnostics() async {
        await tester.ensureVisible(diagnostics);
        await tester.tap(diagnostics);
        await tester.pumpAndSettle();
      }
      expect(input, findsNothing);
      await openDiagnostics();
      await tester.enterText(input, wire);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(await storage.read(key: QuantScoutScreen.storageKey), wire);
      final bars = find.text(code == 'ar'
          ? 'آخر 256 شمعة مغلقة من بيانات التطوير'
          : 'Last 256 closed bars from development data');
      expect(bars, findsOneWidget);
      expect(input, findsNothing);

      await open(other);
      expect(bars, findsNothing);
      expect(input, findsNothing);
      await openDiagnostics();
      expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
      expect(await storage.read(key: QuantScoutScreen.storageKey), wire);

      await open(intent);
      expect(bars, findsOneWidget);
      expect(input, findsNothing);
      final label = find.text(code == 'ar'
          ? 'متوسط العائد اللوغاريتمي (نقطة أساس)'
          : 'Mean log return (bps)');
      await tester.scrollUntilVisible(label, 100,
          scrollable: find.descendant(
              of: find.byKey(const Key('quant-scout-scroll')),
              matching: find.byType(Scrollable)).first);
      final row = find.ancestor(of: label, matching: find.byType(ListTile));
      expect(
          double.tryParse(
              (tester.widget<ListTile>(row).subtitle as Text).data!),
          isNotNull);
      expect(tester.takeException(), isNull);
    }, skip: fixtures == null);
    testWidgets('actual synthetic research receipt renders in $code', (
      tester,
    ) async {
      // Both scripts occur in the Arabic report: Latin names and SHA-256
      // must remain legible while the UI uses the Arabic evidence font.
      await tester.runAsync(() async {
        for (final language in ['ar', 'en']) {
          final path =
              Platform.environment['QUANT_${language.toUpperCase()}_FONT']!;
          final loader = FontLoader('QuantEvidence-$language')
            ..addFont(
              Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
            );
          await loader.load();
        }
        final icons = FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(
              File(Platform.environment['QUANT_ICON_FONT']!)
                  .readAsBytesSync())));
        await icons.load();
      });
      final intent = File('$fixtures/intent.json').readAsStringSync();
      final timeline = File('$fixtures/timeline.json').readAsStringSync();
      FlutterSecureStorage.setMockInitialValues({
        Preview34QuantIntentScreen.storageKey: intent,
        Preview34QuantIntentScreen.timelineKey: timeline,
        QuantRiskScreen.storageKey:
            File('$fixtures/risk.json').readAsStringSync(),
        QuantScoutScreen.storageKey:
            File('$fixtures/scout.json').readAsStringSync(),
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const witness = ValueKey('quant-image');
      final shell = RepaintBoundary(
        key: witness,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(
            fontFamily: 'QuantEvidence-$code',
            fontFamilyFallback: [
              code == 'ar' ? 'QuantEvidence-en' : 'QuantEvidence-ar',
            ],
          ),
          home: const Preview34QuantIntentScreen(),
        ),
      );
      await tester.pumpWidget(shell);
      await tester.pumpAndSettle();

      Future<void> capture(String name) async {
        expect(tester.takeException(), isNull);
        final surface = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(witness),
        );
        final bytes = await tester.runAsync(() async {
          final image = await surface.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        File('$render/$name-$code.png').writeAsBytesSync(bytes!);
      }

      expect(
        find.byKey(const Key('quant-intent-status')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('400').hitTestable(), findsOneWidget);
      expect(
          find.byKey(const Key('quant-execution-count-chart')), findsOneWidget);
      expect(find.byKey(const Key('quant-intent-paste')), findsNothing);
      expect(find.byKey(const Key('quant-advanced-diagnostics')), findsNothing);
      for (final id in QuantRoleReceipt.roles) {
        expect(find.byKey(ValueKey('quant-role-state-$id')), findsOneWidget);
      }
      await capture('backtest');
      final scroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final risk = find.byKey(const Key('quant-risk-open'));
      await tester.scrollUntilVisible(risk, 100, scrollable: scroll);
      await tester.tap(risk);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('quant-risk-reasons')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find
            .textContaining(
                code == 'ar' ? 'الصفقات المغلقة: 24' : 'Closed trades: 24')
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        find
            .text(code == 'ar'
                ? 'لم يُجرَ تحقق مستقل.'
                : 'No independent validation was performed.')
            .hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const Key('quant-risk-paste')), findsNothing);
      await capture('risk');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      final heading = find.byKey(const Key('quant-timeline-heading'));
      final pending = find.text(
        code == 'ar' ? 'أدوار لم تُشغّل' : 'Roles not run',
      );
      await tester.scrollUntilVisible(pending, 120, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(heading.hitTestable(), findsOneWidget);
      expect(
        find
            .text(code == 'ar' ? 'أدوار لم تُشغّل' : 'Roles not run')
            .hitTestable(),
        findsOneWidget,
      );
      await capture('timeline');
      final researcher =
          find.byKey(const ValueKey('quant-role-toggle-strategy_researcher'));
      final researchSteps =
          find.byKey(const ValueKey('quant-role-steps-strategy_researcher'));
      expect(
          find.byKey(const ValueKey('quant-role-toggle-independent_validator')),
          findsNothing);
      expect(researchSteps, findsNothing);
      await tester.scrollUntilVisible(researcher, 90, scrollable: scroll);
      await tester.tap(researcher);
      await tester.pumpAndSettle();
      expect(researchSteps, findsOneWidget);
      expect(find.descendant(of: researchSteps, matching: find.byType(Text)),
          findsNWidgets(2));
      expect(
          find.textContaining(
              code == 'ar' ? 'تشخيص تطوير فقط' : 'Development diagnostic only'),
          findsOneWidget);
      expect(find.byKey(const Key('quant-intent-paste')), findsNothing);
      await tester.ensureVisible(researchSteps);
      await tester.pumpAndSettle();
      await capture('agent-steps');
      await tester.ensureVisible(researcher);
      await tester.pumpAndSettle();
      await tester.tap(researcher);
      await tester.pumpAndSettle();
      expect(researchSteps, findsNothing);

      final scout = find.byKey(const Key('quant-scout-open'));
      await tester.scrollUntilVisible(scout, 100, scrollable: scroll);
      await tester.tap(scout);
      await tester.pumpAndSettle();
      final scoutSample = find.text(code == 'ar'
          ? 'آخر 256 شمعة مغلقة من بيانات التطوير'
          : 'Last 256 closed bars from development data');
      expect(scoutSample.hitTestable(), findsOneWidget);
      expect(find.textContaining('BTCUSDT').hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('quant-scout-paste')), findsNothing);
      await capture('scout');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      // A forward run belongs to a different backtest and must not render
      // until its exact parent is reopened from local secure storage.
      const storage = FlutterSecureStorage();
      final forward = File('$fixtures/forward.json').readAsStringSync();
      await storage.write(key: QuantForwardScreen.storageKey, value: forward);
      final openForward = find.byKey(const Key('quant-forward-open'));
      final result = find.byKey(const Key('quant-forward-result'));
      await tester.tap(openForward);
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      final forwardAppBar = find.byType(AppBar).hitTestable();
      expect(forwardAppBar, findsOneWidget);
      final localizations = MaterialLocalizations.of(tester.element(forwardAppBar));
      final back = find.byTooltip(localizations.backButtonTooltip).hitTestable();
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(openForward.hitTestable(), findsOneWidget);

      await storage.write(
          key: Preview34QuantIntentScreen.storageKey,
          value: File('$fixtures/forward-parent.json').readAsStringSync());
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(shell);
      await tester.pumpAndSettle();
      await tester.tap(openForward);
      await tester.pumpAndSettle();
      expect(result.hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('quant-forward-paste')), findsNothing);
      final start = tester.widget<Text>(
          find.byKey(const Key('quant-forward-start-utc')).hitTestable());
      final end = tester.widget<Text>(
          find.byKey(const Key('quant-forward-end-utc')).hitTestable());
      expect(start.data, '2025-01-01T03:25:00.000Z');
      expect(end.data, '2025-01-01T06:40:00.000Z');
      expect(start.textDirection, TextDirection.ltr);
      expect(end.textDirection, TextDirection.ltr);
      final stats = tester.widget<Text>(result).data!;
      expect(stats, contains(code == 'ar' ? '195 من 400' : '195 of 400'));
      expect(
          stats, contains(code == 'ar' ? '1 صفقة مغلقة' : '1 closed trades'));
      expect(
          find
              .text(code == 'ar'
                  ? 'بيانات تطوير سبق إتاحتها؛ ليست عينة مستقلة.'
                  : 'Previously available development data; not out-of-sample.')
              .hitTestable(),
          findsOneWidget);
      expect(await storage.read(key: QuantForwardScreen.storageKey), forward);
      await capture('forward');
    }, skip: fixtures == null || render == null);
  }
}
