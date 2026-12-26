import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' as sqlite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_paper_desk.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  sqfliteFfiInit();
  testWidgets('shell keeps the same paper desk usable through Android resume', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync('paper-shell-');
    final fixtureFactory = createDatabaseFactoryFfi(noIsolate: true);
    await tester.runAsync(
      () => fixtureFactory.setDatabasesPath(directory.path),
    );
    sqlite.databaseFactory = fixtureFactory;
    addTearDown(() {
      directory.deleteSync(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: preview34Theme(Brightness.light),
        home: Preview34Shell(
          dark: false,
          onDark: (_) {},
          locale: const Locale('en'),
          onLocale: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview34-tab-4')));
    await tester.pumpAndSettle();
    final open = find.byKey(const Key('quant-open-paper-desk'));
    await tester.scrollUntilVisible(
      open,
      200,
      scrollable: find.descendant(
        of: find.byKey(const Key('preview-quant-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    expect(open.hitTestable(), findsOneWidget);
    await tester.tap(open.hitTestable());
    await tester.pumpAndSettle();

    final desk = find.byType(Preview34QuantPaperDesk);
    final initialDesk = tester.state(desk);
    bool canToggleHalt() {
      final toggle = find.byKey(const Key('quant-paper-toggle-halt'));
      return toggle.evaluate().isNotEmpty &&
          tester.widget<PreviewAction>(toggle).onPressed != null;
    }

    Future<void> waitForJournal() async {
      for (var n = 0; n < 80 && !canToggleHalt(); n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(canToggleHalt(), isTrue);
    }

    await waitForJournal();
    for (final lifecycle in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(lifecycle);
    }
    expect(tester.widget<Preview34QuantPaperDesk>(desk).current(), isFalse);
    for (final lifecycle in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(lifecycle);
    }
    await tester.pump();
    expect(tester.state(desk), same(initialDesk));
    expect(tester.widget<Preview34QuantPaperDesk>(desk).current(), isTrue);
    await waitForJournal();
    expect(find.text('This visit expired. Reopen the desk.'), findsNothing);
    await tester.tap(find.byKey(const Key('quant-paper-back')));
    await tester.pumpAndSettle();
    expect(desk, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    expect(tester.takeException(), isNull);
  });
}
