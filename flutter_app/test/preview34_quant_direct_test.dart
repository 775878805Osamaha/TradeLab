import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_launcher.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';

void main() {
  testWidgets('direct desk submits only the explicit Spot archive scope', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final desk = PreviewQuantWorkspace();
    addTearDown(desk.dispose);
    final launcher = PreviewQuantNativeLauncher();
    var generation = 0;
    PreviewQuantResearchScope? selected;
    bool Function()? selectionStillCurrent;
    final detach = launcher.attach((_, scope, current) async {
      selected = scope;
      selectionStillCurrent = current;
      return PreviewQuantLaunch.noStrategy;
    });
    addTearDown(detach);
    await tester.pumpWidget(
      MaterialApp(
        home: Preview34QuantWorkspaceScreen(
          workspace: desk,
          launcher: launcher,
          embedded: true,
          researchCurrent: () {
            final captured = generation;
            return () => captured == generation;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final choose = find.byKey(const Key('quant-research-choose-strategy'));
    expect(tester.widget<PreviewAction>(choose).onPressed, isNull);
    expect(find.byKey(const Key('preview-quant-back')), findsNothing);

    await tester.tap(find.byKey(const Key('quant-research-symbol')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quant-research-option-ETHUSDT')));
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewAction>(choose).onPressed, isNull);
    await tester.tap(find.byKey(const Key('quant-research-frame')));
    await tester.pumpAndSettle();
    final frame = find.byKey(const Key('quant-research-option-5m'));
    await tester.ensureVisible(frame);
    await tester.tap(frame);
    await tester.pumpAndSettle();

    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(selected?.symbol, 'ETHUSDT');
    expect(selected?.interval, '5m');
    expect(selected?.timeframeMs, 300000);
    expect(selectionStillCurrent?.call(), isTrue);
    generation++;
    expect(selectionStillCurrent?.call(), isFalse);
    expect(find.byKey(const Key('quant-research-unavailable')), findsOneWidget);
    expect(find.text('Save a Pine strategy first.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('retiring the route cancels the in-flight archive mount', (
    tester,
  ) async {
    final retirement = ValueNotifier(false);
    addTearDown(retirement.dispose);
    final blocked = Completer<PreviewDeepDriver?>();
    PreviewDeepCancellation? token;
    var reports = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PreviewDeepBacktest(
          retirement: retirement,
          discoverDriver: (cancellation) {
            token = cancellation;
            return blocked.future;
          },
          onVerified: (_) => reports++,
        ),
      ),
    );
    expect(token?.requested, isFalse);
    retirement.value = true;
    expect(token?.requested, isTrue);
    blocked.complete(null);
    await tester.pumpAndSettle();
    expect(reports, 0);
    expect(
      find.text('No verified local archive is mounted. Run is unavailable.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('retirement rejects a complete late engine result', (
    tester,
  ) async {
    final retirement = ValueNotifier(false);
    addTearDown(retirement.dispose);
    final driver = _LateDriver();
    final reports = <PreviewDeepReceipt>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: PreviewDeepBacktest(
          retirement: retirement,
          driver: driver,
          onVerified: reports.add,
        ),
      ),
    );
    final launch = find.byKey(const Key('deep-run'));
    await tester.ensureVisible(launch);
    await tester.tap(launch);
    await tester.pump();
    expect(driver.token?.requested, isFalse);
    retirement.value = true;
    expect(driver.token?.requested, isTrue);
    driver.result.complete(
      PreviewDeepReceipt(
        window: driver.window!,
        processed: 365,
        sha256: 'a' * 64,
      ),
    );
    await tester.pumpAndSettle();
    expect(reports, isEmpty);
    expect(find.text('Completed with a verified receipt'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved history and new research share one revocable chart owner',
      (tester) async {
    final launcher = PreviewQuantNativeLauncher();
    final done = Completer<PreviewQuantLaunch>();
    var researchCalls = 0, savedCalls = 0;
    bool Function()? valid;
    final detach = launcher.attach(
      (_, __, ___) async {
        researchCalls++;
        return PreviewQuantLaunch.opened;
      },
      openHistory: (_, current) {
        savedCalls++;
        valid = current;
        return done.future;
      },
    );
    late BuildContext root;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      root = context;
      return const SizedBox();
    })));
    expect(launcher.hasSavedRuns, isTrue);
    final opened = launcher.openSavedRuns(root, () => true);
    await tester.pump();
    expect(savedCalls, 1);
    expect(valid?.call(), isTrue);
    expect(
        await launcher.openResearch(
            root, const PreviewQuantResearchScope('BTCUSDT', '1m'), () => true),
        PreviewQuantLaunch.busy);
    expect(researchCalls, 0);
    detach();
    expect(valid?.call(), isFalse);
    expect(launcher.hasSavedRuns, isFalse);
    done.complete(PreviewQuantLaunch.unavailable);
    expect(await opened, PreviewQuantLaunch.unavailable);
  });
}

final class _LateDriver implements PreviewDeepDriver {
  @override
  final coverage = PreviewDeepCoverage(
    symbol: 'BINANCE:BTCUSDT',
    timeframe: '1D',
    firstUtc: DateTime.utc(2025, 3, 31),
    endUtc: DateTime.utc(2026, 3, 31),
    interval: const Duration(days: 1),
    candles: 365,
    maxRunBars: 1000,
  );

  PreviewDeepCancellation? token;
  PreviewDeepWindow? window;
  final result = Completer<PreviewDeepReceipt>();

  @override
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  }) {
    this.window = window;
    token = cancellation;
    return result.future;
  }
}
