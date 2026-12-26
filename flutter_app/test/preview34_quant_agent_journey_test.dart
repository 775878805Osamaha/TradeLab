import 'dart:async';
import 'dart:io';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_research.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_agent_run.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_local_research.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_shell.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';

void main() {
  test('agent review refuses mixed Pine receipts and permission drift', () {
    final context = <String, dynamic>{
      'experiment_sha256': 'a' * 64, 'strategy_revision_sha256': 'b' * 64,
      'data_sha256': 'c' * 64,
    };
    final source = 'd' * 64;
    final receipt = <String, dynamic>{
      'schema': 'tradelab.quant.intent-backtest.v1',
      'scope': 'local_binance_spot_development_only',
      'experiment_sha256': 'a' * 64, 'strategy_revision_sha256': 'b' * 64,
      'development_data_sha256': 'c' * 64, 'status': 'BACKTESTED',
      'executed': true, 'paper_eligible': false, 'validation_performed': false,
      'backtest': <String, dynamic>{'source_sha256': source},
    };
    expect(preview34AgentReceiptMatches(context, receipt, source), isTrue);
    expect(preview34AgentReceiptMatches(context, {...receipt,
      'executed': false, 'status': 'COMPILE_REJECTED', 'backtest': null}, source), isTrue);
    for (final key in receipt.keys) {
      expect(preview34AgentReceiptMatches(context, {...receipt}..remove(key), source),
          isFalse, reason: key);
    }
    for (final key in ['experiment_sha256','strategy_revision_sha256','development_data_sha256']) {
      expect(preview34AgentReceiptMatches(context, {...receipt, key: 'e' * 64}, source), isFalse);
    }
    expect(preview34AgentReceiptMatches(context, {...receipt, 'paper_eligible': true}, source), isFalse);
    expect(preview34AgentReceiptMatches(context, receipt, 'f' * 64), isFalse);
  });

  final locale = Platform.environment['TRADELAB_04C_RENDER_LANGUAGE'] ?? 'en';
  final frames = Platform.environment['TRADELAB_04C_RENDER_DIR'];
  testWidgets('admitted archive from Quant Desk runs CPython roles and reopens',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    const border = Key('research-render-boundary');
    if (frames != null) {
      for (final (family, env) in [
        ('DeskLatin', 'TRADELAB_DESK_PAPER_LATIN'),
        ('DeskArabic', 'TRADELAB_DESK_PAPER_ARABIC'),
        ('MaterialIcons', 'TRADELAB_DESK_PAPER_ICONS'),
      ]) {
        final raw = File(Platform.environment[env]!).readAsBytesSync();
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
      Directory(frames).createSync(recursive: true);
    }

    final theme =
        preview34Theme(locale == 'ar' ? Brightness.light : Brightness.dark);
    await tester.pumpWidget(RepaintBoundary(
      key: border,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: frames == null
            ? theme
            : theme.copyWith(
                textTheme: theme.textTheme.apply(
                    fontFamily: 'DeskLatin',
                    fontFamilyFallback: const ['DeskArabic']),
              ),
        home: Preview34Shell(
          dark: locale == 'en',
          locale: Locale(locale),
          onDark: (_) {},
          onLocale: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(Key(key));
    await tester.tap(by('preview34-tab-4'));
    await tester.pumpAndSettle();
    if (!Preview34QuantLocalResearch.available) {
      expect(by('quant-open-local-agent-research'), findsNothing);
      expect(find.byType(Preview34QuantLocalResearch), findsNothing);
      return;
    }
    var frame = 0;
    Future<void> snapshot(String path) async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(border));
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        File(path).writeAsBytesSync(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      } finally {
        image.dispose();
      }
    }

    Future<void> capture(int count, [String? still]) async {
      // Keep the same animation clock with and without image capture.
      // runAsync also needs to yield to the real CPython worker's event loop.
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        if (frames == null) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          continue;
        }
        await snapshot(
            '$frames/frame-${(frame++).toString().padLeft(5, '0')}.png');
      }
      if (frames != null && still != null) await snapshot('$frames/$still.png');
    }

    Future<void> tap(String key) async {
      final finder = by(key);
      expect(finder, findsOneWidget, reason: "Before tapping $key");
      await tester.ensureVisible(finder);
      await tester.pump(const Duration(milliseconds: 40));
      expect(finder.hitTestable(), findsOneWidget,
          reason: 'Target $key is not on the active route');
      await tester.tap(finder);
      await tester.pump();
      await capture(12);
      await tester.pump(const Duration(milliseconds: 350));
    }

    Future<void> until(bool Function() ready,
        {String? stage, String? terminalKey}) async {
      final until = DateTime.now().add(const Duration(seconds: 35));
      while (!ready() && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 45));
        await tester.pump(const Duration(milliseconds: 45));
        if (terminalKey != null && by(terminalKey).evaluate().isNotEmpty) {
          fail('${stage ?? 'Journey'}: '
              '${tester.widget<Text>(by(terminalKey)).data}');
        }
        await capture(1);
      }
      expect(ready(), isTrue, reason: stage);
    }

    bool buttonReady(String key) {
      final matches = by(key).evaluate();
      return matches.length == 1 &&
          tester.widget<PreviewAction>(by(key)).onPressed != null;
    }

    bool saved() {
      if (by('quant-agent-state').evaluate().isEmpty) return false;
      final widget = tester.widget<Text>(by('quant-agent-state'));
      return widget.data!.contains(locale == 'ar' ? 'محفوظ' : 'Saved');
    }

    await tester.runAsync(() async {
      try {
        await capture(30, '01-desk');
        await tap('quant-open-local-agent-research');
        await until(() => by('quant-local-from').evaluate().isNotEmpty);
        final choice = find.widgetWithText(
            PreviewAction,
            Platform.environment['TRADELAB_04C_STRATEGY_TITLE'] ??
                'Archive Pine witness');
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pump();
        await capture(42, '02-scope');
        await tap('quant-local-open-run');
        await until(() => buttonReady('quant-agent-start'));
        await capture(20);
        await tap('quant-agent-start');
        await until(saved);
        final list = by('quant-agent-scroll');
        final scrollable =
            find.descendant(of: list, matching: find.byType(Scrollable));
        await tester.scrollUntilVisible(by('quant-session-status-chief'), 185,
            scrollable: scrollable);
        expect(by('quant-session-status-chief'), findsOneWidget);
        await capture(35, '03-role-status');
        final navigator = Navigator.of(tester.element(list));
        await tap('quant-open-debate');
        expect(find.text(locale == 'ar' ? 'مناظرة الوكلاء' : 'Agent debate'),
            findsWidgets);
        await capture(35, '09-debate');
        navigator.pop();
        await tester.pumpAndSettle();
        await tap('quant-open-risk-review');
        expect(find.text(locale == 'ar' ? 'رفض التنفيذ' : 'Execution vetoed'),
            findsOneWidget);
        await capture(35, '10-risk-review');
        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.text(locale == 'ar' ? 'رفض التنفيذ' : 'Execution vetoed'),
            findsNothing);
        expect(list.hitTestable(), findsOneWidget);
        await tester.scrollUntilVisible(by('quant-agent-role-scout'), 185,
            scrollable: scrollable);
        await tap('quant-agent-role-scout');
        await capture(40, '04-evidence');
        navigator.pop();
        await tester.pump(const Duration(milliseconds: 380));
        await tester.scrollUntilVisible(by('quant-run-cash'), 250,
            scrollable: scrollable);
        await until(() => buttonReady('quant-run-cash'));
        await tap('quant-run-cash');
        await until(
          () => by('quant-cash-forward-zero').evaluate().isNotEmpty,
          stage: 'Cash comparison did not produce the baseline ledger',
          terminalKey: 'quant-cash-problem',
        );
        await capture(30, '07-cash-comparison');
        final ledger = by('quant-cash-forward-zero');
        await tester.ensureVisible(ledger);
        await tester.tap(ledger);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 380));
        await until(
            () => find.byType(PreviewDeepEquityCurve).evaluate().isNotEmpty);
        await capture(26, '08-cash-ledger');
        navigator.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 380));
        await tester.scrollUntilVisible(by('quant-agent-analytics'), 280,
            scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(by('quant-agent-analytics'), findsOneWidget);
        await capture(25, '05-comparison');
        await tester.scrollUntilVisible(find.textContaining('Freqtrade'), 170,
            scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(find.textContaining('Freqtrade'), findsOneWidget);
        await capture(25);
        await tap('quant-agent-back');
        await until(() => buttonReady('quant-local-refresh-dashboard'));
        // Reopen the persisted intent, not a new run with the same parameters.
        final savedRow = find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> &&
              key.value.startsWith('quant-saved-research-');
        });
        final session = find.ancestor(
          of: find.text(Platform.environment['TRADELAB_04C_STRATEGY_TITLE'] ??
              'Archive Pine witness'),
          matching: savedRow,
        );
        final setup = find.descendant(
          of: by('quant-app-research-setup'),
          matching: find.byType(Scrollable),
        ).first;
        final position = tester.state<ScrollableState>(setup).position;
        position.jumpTo(position.minScrollExtent);
        await tester.pumpAndSettle();
        for (var step = 0; step < 50 && session.evaluate().isEmpty; step++) {
          if (position.extentAfter <= 0) break;
          position.jumpTo((position.pixels + 160)
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble());
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(session, findsOneWidget,
            reason: 'Saved rows: ${savedRow.evaluate().length}, '
                'scroll: ${position.pixels}/${position.maxScrollExtent}, '
                'archive: ${by("quant-local-from").evaluate().length}');
        await tester.ensureVisible(session);
        await tester.pump(const Duration(milliseconds: 40));
        expect(session.hitTestable(), findsOneWidget);
        await tester.tap(session);
        await tester.pump();
        await capture(12);
        await until(saved);
        await capture(35, '06-reopened');
        final pinned = tester.widget<Preview34QuantAgentRun>(
            find.byType(Preview34QuantAgentRun));
        expect(by('quant-agent-start'), findsNothing);
        await tap('quant-agent-back');
        // Let the real worker process return and release its progress indicator.
        await until(() => buttonReady('quant-local-refresh-dashboard') &&
            by('quant-agent-scroll').evaluate().isEmpty);
        expect(by('quant-agent-scroll'), findsNothing);
        final end = pinned.window.end.millisecondsSinceEpoch;
        final market = 'BINANCE:${pinned.symbol}';
        Future<Preview34QuantAgentRun?> review(int close, bool Function() current) =>
            chartAgentReview(symbol: market, interval: pinned.interval,
                closeMs: close, scripts: [pinned.script], current: current);
        expect(await review(end - 1, () => true), isNull);
        // Last 20 rows of test_desk_agent_bridge.provision's 400-row fixture.
        final bars = [
          for (int i = 380; i < 400; i++)
            PineChartCandle(TradeCandle(500.0-i, 502.0-i, 498.0-i, 501.0-i,
                sourceVolume: 1), end-(400-i)*60000, end-(399-i)*60000),
        ];
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        unawaited(nav.push<void>(MaterialPageRoute(builder: (_) => ChartResearch(
          symbol: market, interval: pinned.interval, step: 60000,
          bars: bars, source: 'Synthetic Linux fixture', studies: const [],
          replay: false, readAgents: (active) => review(end, active),
        ))));
        await capture(24, '11-assistant');
        await tap('research-agents');
        await until(saved, terminalKey: 'quant-agent-error', stage: 'assistant review');
        expect(tester.widget<Preview34QuantAgentRun>(find.byType(Preview34QuantAgentRun))
            .savedIntent, pinned.savedIntent);
        expect(by('quant-agent-start'), findsNothing);
        await capture(18, '12-assistant-report');
        await tap('quant-agent-back');
        await until(() => by('research-agents').evaluate().isNotEmpty);
        nav.pop();
        await capture(12);
      } catch (e, stack) {
        fail('$e\n$stack');
      }
    });
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });
}
