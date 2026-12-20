import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_history_archive.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_settings.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

const channel = MethodChannel('tradelab.preview.ownerHistory');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  void native(Future<Object?> Function(MethodCall) callback) {
    messenger.setMockMethodCallHandler(channel, callback);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  test(
    'disabled authority reads capability only and never launches picker',
    () async {
      final calls = <String>[];
      native((call) async {
        calls.add(call.method);
        expect(call.arguments, isNull);
        return false;
      });
      final controller = PreviewArchiveController();
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.chooseArchive();
      expect(controller.state, PreviewArchiveState.unavailable);
      expect(calls, ['available']);
    },
  );

  test(
    'cancel result cannot hide completed import or report readiness',
    () async {
      final importer = Completer<String?>();
      final cancelling = Completer<bool>();
      native(
        (call) async => switch (call.method) {
          'available' => true,
          'installed' => false,
          'import' => await importer.future,
          'cancel' => await cancelling.future,
          _ => fail('unexpected method'),
        },
      );
      final controller = PreviewArchiveController();
      addTearDown(controller.dispose);
      await controller.refresh();
      final importing = controller.chooseArchive();
      final cancel = controller.cancel();
      expect(controller.state, PreviewArchiveState.cancelling);
      importer.complete('installed_relaunch');
      await importing;
      cancelling.complete(false);
      await cancel;
      expect(controller.state, PreviewArchiveState.installed);
      expect(controller.notice, PreviewArchiveNotice.relaunch);
    },
  );

  test('accepted cancellation waits for native import completion', () async {
    final importer = Completer<String?>();
    var imports = 0;
    native(
      (call) async => switch (call.method) {
        'available' || 'installed' || 'cancel' => true,
        'import' =>
          (++imports == 1) ? await importer.future : fail('duplicate import'),
        _ => fail('unexpected method'),
      },
    );
    final controller = PreviewArchiveController();
    addTearDown(controller.dispose);
    await controller.refresh();
    final importing = controller.chooseArchive();
    await controller.chooseArchive();
    await controller.cancel();
    expect(controller.state, PreviewArchiveState.cancelling);
    importer.complete(null);
    await importing;
    expect(controller.state, PreviewArchiveState.installed);
    expect(controller.notice, PreviewArchiveNotice.cancelled);
    expect(imports, 1);
  });

  test(
    'disposing ignores late enablement and does not query private presence',
    () async {
      final capability = Completer<bool>();
      final calls = <String>[];
      native((call) async {
        calls.add(call.method);
        return capability.future;
      });
      final controller = PreviewArchiveController();
      final refresh = controller.refresh();
      controller.dispose();
      capability.complete(true);
      await refresh;
      expect(calls, ['available']);
    },
  );

  testWidgets(
    'route separates local presence, verification and external download',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final calls = <MethodCall>[];
      native((call) async {
        calls.add(call);
        return true;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: preview34Theme(Brightness.dark),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Preview34Settings(
              dark: true,
              locale: const Locale('en'),
              onDark: (_) {},
              onLocale: (_) {},
            ),
          ),
        ),
      );
      expect(calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('preview34-owner-history')));
      await tester.pumpAndSettle();
      expect(find.textContaining('does not download'), findsOneWidget);
      expect(find.textContaining('is present'), findsOneWidget);
      expect(find.textContaining('when launched'), findsOneWidget);
      expect(find.textContaining('Mounted'), findsNothing);
      expect(calls.map((call) => call.method), ['available', 'installed']);
      expect(calls.every((call) => call.arguments == null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'research route confirms import then returns for independent worker check',
    (tester) async {
      final calls = <String>[];
      native((call) async {
        calls.add(call.method);
        return switch (call.method) {
          'available' => true,
          'installed' => false,
          'import' => 'installed_relaunch',
          _ => fail('unexpected method'),
        };
      });
      final controller = PreviewArchiveController();
      addTearDown(controller.dispose);
      bool? recheck;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  recheck = await showPreviewResearchArchive(context, controller);
                },
                child: const Text('Open archive'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open archive'));
      await tester.pumpAndSettle();
      final choose = find.byKey(const ValueKey('preview34-owner-history-choose'));
      final verify = find.byKey(
        const ValueKey('preview34-owner-history-check-research'),
      );
      expect(verify, findsNothing);
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(recheck, isNull);
      expect(find.textContaining('verify coverage'), findsOneWidget);
      expect(choose, findsNothing);
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(recheck, isTrue);
      expect(calls, ['available', 'installed', 'import']);
    },
  );

  testWidgets(
    'RTL import shows indeterminate progress and redacts native details',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final importer = Completer<String?>();
      native(
        (call) async => switch (call.method) {
          'available' => true,
          'installed' => false,
          'import' => await importer.future,
          _ => fail('unexpected request'),
        },
      );
      final controller = PreviewArchiveController();
      addTearDown(controller.dispose);
      unawaited(controller.refresh());
      await tester.pumpWidget(
        MaterialApp(
          theme: preview34Theme(Brightness.light),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: PreviewArchivePane(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('لا يوجد أرشيف مثبت.'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('preview34-owner-history-choose')),
      );
      await tester.pump();
      final progress = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('preview34-owner-history-progress')),
      );
      expect(progress.value, isNull);
      importer.completeError(
        PlatformException(
          code: 'PREVIEW_HISTORY_ADMISSION_FAILED',
          message: 'content://private/OWNER',
          details: 'private-package-hash',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('لم يجتز الأرشيف التحقق'), findsOneWidget);
      expect(find.textContaining('OWNER'), findsNothing);
      expect(find.textContaining('private-package-hash'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
