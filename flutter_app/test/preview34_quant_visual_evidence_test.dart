import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_forward_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_forward_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_intent_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_execution_audit.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_role_receipt.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_scout_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_risk_screen.dart';

class _AuditBundle extends CachingAssetBundle {
  _AuditBundle(this.raw);
  final String raw;

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      key.endsWith('execution-audit.json') ? raw : super.loadString(key, cache: cache);
}

class _ScoutFaultStore implements FlutterSecureStorage {
  String? raw;
  bool offline = true;
  bool interrupted = false;
  int writes = 0;
  Future<String?> _read() async {
    if (offline) throw StateError('offline');
    return raw;
  }
  Future<void> _write(String value) async {
    if (interrupted) throw StateError('interrupted');
    writes++;
    raw = value;
  }
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #read) return _read();
    if (call.memberName == #write) return _write(call.namedArguments[#value] as String);
    throw StateError('unexpected operation');
  }
}

void main() {
  final file = File('assets/research/execution-audit.json');
  test('execution evidence rejects inconsistent economic and timing data', () async {
    final raw = file.readAsStringSync();
    expect((await readExecutionAudit(_AuditBundle(raw)))['synthetic'], hasLength(11));
    for (final mutate in <void Function(Map)>[
      (t) => t['pine']['fills'][0][4] = '0.00186001',
      (t) => t['nautilus']['cash'] = 'NaN',
      (t) => t['pine']['equity'][3] = '10000',
      (t) => t['nautilus']['fills'][0][2] = '0.5',
      (t) => t['events'][1][1] = 3,
      (t) => t['activated'] = [0],
      (t) => t['prices'][2] = 94,
    ]) {
      final data = jsonDecode(raw);
      final row = (data['synthetic'] as List).firstWhere(
          (r) => r['kind'] == 'limit' && r['qty'] == '0.2');
      mutate(row['trace']);
      await expectLater(readExecutionAudit(_AuditBundle(jsonEncode(data))),
          throwsFormatException);
    }
  });
  final fixtures = Platform.environment['QUANT_FIXTURES'];
  final render = Platform.environment['QUANT_RENDER'];
  testWidgets('Scout imports only against a fresh witness and recovers after failure', (tester) async {
    String fixture(String name) => File('$fixtures/$name.json').readAsStringSync();
    final wire = fixture('scout');
    final store = _ScoutFaultStore()..raw = '{';
    final page = MaterialApp(home: QuantScoutScreen(
      backtest: QuantIntentReceipt.parse(fixture('intent')),
      timeline: QuantRoleReceipt.parse(fixture('timeline')),
      storage: store,
    ));
    Future<void> tap(String suffix) async {
      final target = find.byKey(Key('quant-scout-$suffix'));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    store.offline = false;
    await tap('retry');
    expect(store.raw, '{');
    store.raw = null;
    await tap('retry');
    await tap('diagnostics');
    await tester.enterText(find.byKey(const Key('quant-scout-paste')), wire);
    store.interrupted = true;
    await tap('save');
    expect(store.raw, isNull);
    store.interrupted = false;
    store.raw = ' $wire';
    await tap('save');
    expect(store.writes, 0);
    expect(store.raw, ' $wire');
    await tap('retry');
    expect(find.text('Last 256 closed bars from development data'), findsOneWidget);
    expect(store.writes, 0);
  }, skip: fixtures == null);
  for (final code in ['ar', 'en']) {
    testWidgets('Scout imports reconcile development windows and reject stale links in $code',
        (tester) async {
      tester.view.physicalSize = const Size(340, 710);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const storage = FlutterSecureStorage();
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      String fixture(String name) => File('$fixtures/$name.json').readAsStringSync();
      final records = {
        Preview34QuantIntentScreen.storageKey: fixture('intent'),
        Preview34QuantIntentScreen.timelineKey: fixture('timeline'),
        QuantScoutScreen.storageKey: fixture('scout'),
        QuantForwardScreen.storageKey: fixture('same-forward'),
        QuantRiskScreen.storageKey: fixture('risk'),
      };
      FlutterSecureStorage.setMockInitialValues(Map.of(records));
      await tester.pumpWidget(MaterialApp(
        locale: Locale(code),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Preview34QuantIntentScreen(storage: storage),
      ));
      await tester.pumpAndSettle();
      Future<void> audit() async {
        final target = find.byKey(const Key('ep40-reconcile'));
        final scroll = find.descendant(of: find.byType(ListView),
            matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(target, 110, scrollable: scroll);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await audit();
      expect(find.byKey(const Key('ep40-reconciled')), findsOneWidget);
      expect(find.textContaining('195'), findsWidgets);
      expect(find.textContaining(code == 'ar' ? 'رفض المخاطر مسجّل' : 'Risk veto recorded'), findsOneWidget);
      await storage.delete(key: QuantRiskScreen.storageKey);
      await audit();
      expect(find.textContaining(code == 'ar' ? 'مراجعة المخاطر غائبة' : 'Risk review missing'), findsOneWidget);

      final original = records[QuantForwardScreen.storageKey]!;
      for (final field in ['evaluation_open_ms', 'input_sha256']) {
        final body = jsonDecode(jsonDecode(original)['body'] as String) as Map;
        if (field == 'input_sha256') {
          body['result'][field] = 'a' * 64;
        } else {
          body[field] = (body[field] as int) + 1;
        }
        final raw = jsonEncode(body);
        await storage.write(key: QuantForwardScreen.storageKey, value: jsonEncode({
          'body': raw, 'sha256': sha256.convert(utf8.encode(raw)).toString(),
        }));
        await audit();
        expect(find.byKey(const Key('ep40-reconcile-failed')), findsOneWidget);
        expect(find.byKey(const Key('ep40-reconciled')), findsNothing);
      }
      await storage.write(key: QuantForwardScreen.storageKey, value: original);
      await storage.write(key: Preview34QuantIntentScreen.storageKey, value: fixture('different-intent'));
      await audit();
      expect(find.byKey(const Key('ep40-reconcile-failed')), findsOneWidget);
      expect(find.byKey(const Key('ep40-reconciled')), findsNothing);
      expect(await storage.read(key: QuantForwardScreen.storageKey), original);
    }, skip: fixtures == null);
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
          scrollable: find
              .descendant(
                  of: find.byKey(const Key('quant-scout-scroll')),
                  matching: find.byType(Scrollable))
              .first);
      final row = find.ancestor(of: label, matching: find.byType(ListTile));
      expect(
          double.tryParse(
              (tester.widget<ListTile>(row).subtitle as Text).data!),
          isNotNull);
      expect(tester.takeException(), isNull);
    }, skip: fixtures == null);
    testWidgets('dashboard fails closed and refreshes receipts for $code',
        (tester) async {
      const storage = FlutterSecureStorage();
      String fixture(String name) =>
          File('$fixtures/$name.json').readAsStringSync();
      final own = fixture('intent');
      final orphan = fixture('forward');
      FlutterSecureStorage.setMockInitialValues({
        Preview34QuantIntentScreen.storageKey: own,
        QuantForwardScreen.storageKey: orphan,
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      await tester.pumpWidget(MaterialApp(
        locale: Locale(code),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Preview34QuantIntentScreen(storage: storage),
      ));
      await tester.pumpAndSettle();
      final riskLine =
          find.byKey(const ValueKey('quant-saved-decision-risk-state'));
      final forwardLine =
          find.byKey(const ValueKey('quant-saved-decision-forward-state'));
      final unavailable = code == 'ar'
          ? 'التقرير المحفوظ غير متاح لهذا الاختبار.'
          : 'The saved report is unavailable for this backtest.';
      expect(tester.widget<Text>(forwardLine).data, unavailable);
      expect(tester.widget<Text>(riskLine).data,
          code == 'ar' ? 'لا يوجد تقرير محفوظ.' : 'No saved report.');
      final review = find.byKey(const ValueKey('quant-saved-decision-risk'));
      await tester.ensureVisible(review);
      await tester.tap(review);
      await tester.pumpAndSettle();
      final diagnostics = find.byKey(const Key('quant-risk-diagnostics'));
      await tester.ensureVisible(diagnostics);
      await tester.tap(diagnostics);
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('quant-risk-paste'));
      await tester.enterText(input, fixture('risk'));
      final save = find.byKey(const Key('quant-risk-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quant-risk-reasons')), findsOneWidget);
      expect(find.byKey(const Key('quant-risk-back')).hitTestable(),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('quant-risk-back')));
      await tester.pumpAndSettle();
      expect(
          tester.widget<Text>(riskLine).data,
          code == 'ar'
              ? 'لا اعتماد: لم يُجرَ تحقق مستقل.'
              : 'Not approved: independent validation was not performed.');
      expect(tester.widget<Text>(forwardLine).data, unavailable);
      expect(await storage.read(key: QuantForwardScreen.storageKey), orphan);
      await tester.pumpWidget(const SizedBox());
      await storage.write(
          key: Preview34QuantIntentScreen.storageKey,
          value: fixture('different-intent'));
      await tester.pumpWidget(MaterialApp(
        locale: Locale(code),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Preview34QuantIntentScreen(storage: storage),
      ));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(riskLine).data, unavailable);
      expect(
          await storage.read(key: QuantRiskScreen.storageKey), fixture('risk'));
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
        QuantForwardScreen.storageKey:
            File('$fixtures/same-forward.json').readAsStringSync(),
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
          theme: preview34Theme(
            code == 'ar' ? Brightness.dark : Brightness.light,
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
      await capture('backtest');
      final scroll = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      final savedForward = QuantForwardReceipt.parse(
        File('$fixtures/same-forward.json').readAsStringSync(),
        QuantIntentReceipt.parse(intent),
      );
      expect(savedForward.bars, 195);
      final riskLine =
          find.byKey(const ValueKey('quant-saved-decision-risk-state'));
      final forwardLine =
          find.byKey(const ValueKey('quant-saved-decision-forward-state'));
      await tester.scrollUntilVisible(forwardLine, 100, scrollable: scroll);
      await tester.ensureVisible(riskLine);
      await tester.pumpAndSettle();
      expect(
          tester.widget<Text>(riskLine).data,
          code == 'ar'
              ? 'لا اعتماد: لم يُجرَ تحقق مستقل.'
              : 'Not approved: independent validation was not performed.');
      expect(
          tester.widget<Text>(forwardLine).data,
          contains(code == 'ar'
              ? '${savedForward.closed} صفقة مغلقة'
              : '${savedForward.closed} closed trades'));
      expect(riskLine.hitTestable(), findsOneWidget);
      expect(forwardLine.hitTestable(), findsOneWidget);
      await capture('saved-decisions');
      final forwardDetail =
          find.byKey(const ValueKey('quant-saved-decision-forward'));
      await tester.ensureVisible(forwardDetail);
      await tester.tap(forwardDetail);
      await tester.pumpAndSettle();
      final resultLine = find.byKey(const Key('quant-forward-result'));
      expect(resultLine.hitTestable(), findsOneWidget);
      expect(
          tester.widget<Text>(resultLine).data,
          contains(code == 'ar'
              ? '${savedForward.closed} صفقة مغلقة'
              : '${savedForward.closed} closed trades'));
      expect(find.byKey(const Key('quant-forward-paste')), findsNothing);
      final forwardBack = find.byKey(const Key('quant-forward-back'));
      expect(forwardBack.hitTestable(), findsOneWidget);
      await tester.tap(forwardBack);
      await tester.pumpAndSettle();
      expect(forwardLine, findsOneWidget);
      final risk = find.byKey(const ValueKey('quant-saved-decision-risk'));
      await tester.ensureVisible(risk);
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
      expect(find.byKey(const Key('quant-risk-back')).hitTestable(),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('quant-risk-back')));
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
      for (final id in QuantRoleReceipt.roles) {
        final row = find.byKey(ValueKey('quant-role-state-$id'));
        await tester.scrollUntilVisible(row, 50, scrollable: scroll);
        expect(row, findsOneWidget);
        expect(tester.getRect(row).center.dy, inInclusiveRange(56, 1000));
      }
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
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
          find.descendant(
            of: researchSteps,
            matching: find.textContaining(code == 'ar'
                ? 'تشخيص تطوير فقط'
                : 'Development diagnostic only'),
          ),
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
      final back = find.byKey(const Key('quant-forward-back')).hitTestable();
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

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(RepaintBoundary(
        key: witness,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(code),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(
            code == 'ar' ? Brightness.dark : Brightness.light,
            fontFamily: 'QuantEvidence-$code',
            fontFamilyFallback: ['QuantEvidence-en', 'QuantEvidence-ar'],
          ),
          home: DefaultAssetBundle(
            bundle: _AuditBundle(file.readAsStringSync()),
            child: const Scaffold(body: Center(child: ExecutionAuditButton())),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      Future<void> pressAudit(String key) async {
        final target = find.byKey(Key(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await pressAudit('execution-audit-open');
      await pressAudit('audit-tests');
      await capture('execution-grid');
      for (final gap in [('limit', '+0.40004'), ('stop_limit', '+0.20002')]) {
        await pressAudit('trace-${gap.$1}-0.2-0');
        expect(find.text(gap.$2).hitTestable(), findsOneWidget);
        expect(find.text(code == 'ar' ? 'صافي الفرق' : 'Net difference'), findsOneWidget);
        await capture('execution-${gap.$1}');
        await pressAudit('close-trace');
      }
    }, skip: fixtures == null || render == null);
  }
}
