import 'dart:async' show Zone;
import 'support/fault_records.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_entry.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_launcher.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_saved_runs.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_glyph.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_report_store.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_backtest_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const t0 = 1735689600000;
const period = 60000;
const source = '//@version=6\nstrategy("Private witness")';

PineWorkspaceScript _script({
  String code = source,
  String id = 'native-test',
  Map<String, Object> inputs = const {'x': 2, 'y': true},
}) => PineWorkspaceScript(
  id: id, title: 'Private title', kind: PineLaneKind.strategy,
  source: code, inputs: inputs,
);

PreviewDeepReceipt _result({
  bool provenance = true, bool malformed = false, bool points = true,
}) => PreviewDeepReceipt(
  window: (
    start: DateTime.fromMillisecondsSinceEpoch(t0, isUtc: true),
    end: DateTime.fromMillisecondsSinceEpoch(t0 + 3 * period, isUtc: true),
  ),
  processed: 3,
  sha256: 'd' * 64,
  marketProvenance: provenance ? PreviewDeepMarketProvenance(
    archiveSha256: 'a' * 64, marketSha256: 'b' * 64,
  ) : null,
  broker: PreviewDeepBrokerSummary(
    fills: 2, closedTrades: 1, equity: '103.00', netProfit: '3.00',
    openProfit: '0.00', maxDrawdown: '2.00',
    equityCurve: points ? [
      (openMs: t0, equity: 100.0, drawdown: 0.0),
      (openMs: t0 + period, equity: 98.0, drawdown: 2.0),
      (openMs: t0 + 2 * period, equity: malformed ? 104.0 : 103.0, drawdown: 0.0),
    ] : const [],
  ),
);

Future<PreviewDeepReceipt?> _read(QuantNativeReportStore store, {
  String symbol = 'BTCUSDT', int frame = period, PineWorkspaceScript? script,
}) => store.read(symbol: symbol, timeframeMs: frame, script: script ?? _script());

Future<void> _save(QuantNativeReportStore store, PreviewDeepReceipt result) =>
    store.save(symbol: 'BTCUSDT', timeframeMs: period, script: _script(), receipt: result);

final class _SignedFixtureWorker implements PreviewDeepHistoryWorker, PreviewDeepReplayWorker {
  _SignedFixtureWorker(this.wire);
  final Map<String, dynamic> wire;
  var released = false;
  @override
  Future<Map<String, Object?>> deepBacktestCoverage(
      Map<String, Object?> scope) async => Map<String, Object?>.from(wire['coverage'] as Map);
  @override
  Future<Map<String, Object?>> deepBacktestRun(Map<String, Object?> scope, {
    required String source, required Map<String, Object?> inputs,
  }) async {
    expect(source, wire['source']);
    expect(inputs, isEmpty);
    expect(scope['start_ms'], 0);
    expect(scope['end_ms'], 400 * period);
    return Map<String, Object?>.from(wire['result'] as Map);
  }

  @override
  Future<Map<String, Object?>> deepReplaySeek(Map<String, Object?> series, {
    required String source, required Map<String, Object?> inputs,
    required bool persist,
  }) async {
    expect(source, wire['source']);
    expect(inputs, isEmpty);
    expect(persist, isFalse);
    return Map<String, Object?>.from(
        (wire['replay'] as Map)['${series['close_ms']}'] as Map);
  }

  @override
  Future<void> dispose() async { released = true; }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  const fixturePath = String.fromEnvironment('TRADELAB_NATIVE_QUANT_FIXTURE');
  test('reopens engine-generated signed worker results, no clipboard import', () async {
    final wire = jsonDecode(File(fixturePath).readAsStringSync()) as Map<String, dynamic>;
    expect(wire['fixture'], 'signed_synthetic_native_worker');
    final strategy = _script(code: wire['source'] as String, inputs: const {});
    final workers = <_SignedFixtureWorker>[];
    final token = PreviewDeepCancellation();
    final driver = (await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT', timeframeMs: period, script: strategy,
      cancellation: token, current: () => true,
      worker: () async {
        final worker = _SignedFixtureWorker(wire);
        workers.add(worker);
        return worker;
      },
    ))!;
    final report = await driver.run((
      start: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      end: DateTime.fromMillisecondsSinceEpoch(400 * period, isUtc: true),
    ), cancellation: token, onProcessed: (_) {});
    expect(workers, hasLength(2));
    expect(workers.every((w) => w.released), isTrue);
    expect(report.processed, 400);
    expect(report.broker!.fills, 48);
    expect(report.broker!.closedTrades, 24);
    expect(report.broker!.recentClosed, hasLength(24));
    expect(report.broker!.recentClosed!.last,
      (entryBar: 392, exitBar: 397, direction: 'long', quantity: '1',
       entryPrice: '122.00', exitPrice: '127.00', net: '5.00'));
    expect(report.broker!.equityCurve, hasLength(256));
    await QuantNativeReportStore().save(
      symbol: 'BTCUSDT', timeframeMs: period, script: strategy, receipt: report);
    final reopened = (await _read(QuantNativeReportStore(), script: strategy))!;
    expect(reopened.sha256, report.sha256);
    expect(reopened.broker!.equityCurve, report.broker!.equityCurve);
    expect(reopened.broker!.recentClosed, report.broker!.recentClosed);
    expect(reopened.marketProvenance!.archiveSha256, report.marketProvenance!.archiveSha256);
    expect(await _read(QuantNativeReportStore(), script: _script()), isNull);
  }, skip: fixturePath.isEmpty ? 'Run with the real signed-worker synthetic fixture' : false);

  final journeyFolder = Platform.environment['TRADELAB_RESEARCH_JOURNEY_RENDER'];
  for (final lang in ['ar', 'en']) {
    testWidgets('native Strategy Tester archive run → trades → save → reopen ($lang)',
        (tester) async {
      final wire = jsonDecode(File(fixturePath).readAsStringSync()) as Map<String, dynamic>;
      final strategy = _script(code: wire['source'] as String, inputs: const {});
      final store = QuantNativeReportStore();
      final workers = <_SignedFixtureWorker>[];
      var openings = 0;
      Future<void>? pendingSave;
      Future<PreviewDeepReceipt?>? pendingRead;
      const canvas = Key('research-journey-witness');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (journeyFolder != null) {
        await tester.runAsync(() async {
          for (final code in ['ar', 'en']) {
            final path = Platform.environment['QUANT_${code.toUpperCase()}_FONT']!;
            await (FontLoader('Research-$code')..addFont(Future.value(
                ByteData.sublistView(File(path).readAsBytesSync()))))
                .load().timeout(const Duration(seconds: 12));
          }
        });
      }
      Future<void> capture(String step) async {
        if (journeyFolder == null) return;
        final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(canvas));
        await tester.runAsync(() async {
          final picture = await box.toImage(pixelRatio: 1);
          try {
            final data = (await picture.toByteData(format: ui.ImageByteFormat.png))!;
            File('$journeyFolder/$lang-$step.png').writeAsBytesSync(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
          } finally { picture.dispose(); }
        });
      }
      final motion = Platform.environment['TRADELAB_RESEARCH_JOURNEY_MOTION'] == '1';
      var frameNumber = 0;
      Future<void> motionFrame() =>
          capture('motion-${(frameNumber++).toString().padLeft(3, '0')}');
      Future<void> tap(String key) async {
        final target = find.byKey(Key(key));
        if (target.evaluate().isEmpty) await tester.scrollUntilVisible(target, 180);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        if (motion) await motionFrame();
        await tester.tap(target);
        if (motion) {
          for (var tick = 0; tick < 10; tick++) {
            await tester.pump(const Duration(milliseconds: 32));
            await motionFrame();
          }
        }
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(RepaintBoundary(key: canvas, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(lang), supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: preview34Theme(lang == 'ar' ? Brightness.dark : Brightness.light,
          fontFamily: journeyFolder == null ? null : 'Research-$lang',
          fontFamilyFallback: const ['Research-en', 'Research-ar']),
        home: Scaffold(body: Preview34StrategyResults(
          lanes: [PineWorkspaceLane(strategy)],
          discoverDeepDriverFor: (script, token) => Preview34DeepBacktestDriver.discover(
            spotSymbol: 'BTCUSDT', timeframeMs: period, script: script,
            cancellation: token, current: () => true,
            worker: () async {
              final w = _SignedFixtureWorker(wire);
              workers.add(w);
              return w;
            },
          ),
          reportAccessFor: (script) => PreviewDeepReportAccess(
            current: () => true,
            save: (result) {
              final future = Zone.root.run(() => store.save(symbol: 'BTCUSDT',
                timeframeMs: period, script: script, receipt: result));
              pendingSave = future;
              return future;
            },
            read: () {
              openings++;
              final future = Zone.root.run(() => store.read(symbol: 'BTCUSDT',
                timeframeMs: period, script: script));
              pendingRead = future;
              return future;
            },
          ),
        )),
      )));
      await tester.pumpAndSettle();
      await capture('01-tester');
      await tap('strategy-deep-backtest');
      await capture('02-scope');
      await tap('deep-period-all');
      await capture('03-period');
      await tap('deep-run');
      expect(workers, hasLength(2));
      expect(workers.every((w) => w.released), isTrue);
      await tap('deep-closed-trades');
      expect(find.byKey(const Key('deep-closed-trade-0')), findsOneWidget);
      expect(find.textContaining('127.00'), findsWidgets);
      await capture('04-trades');
      await tap('deep-closed-trade-0');
      expect(workers, hasLength(3));
      final chart = find.byType(PineWorkspaceChart);
      expect(tester.widget<PineWorkspaceChart>(chart).historicalCandles.last.closeUtcMs,
          398 * period);
      await capture('045-replay-exit');
      await tap('preview34-deep-replay-next');
      expect(workers, hasLength(4));
      expect(tester.widget<PineWorkspaceChart>(chart).historicalCandles.last.closeUtcMs,
          399 * period);
      await capture('046-replay-next');
      await tap('preview34-deep-replay-exit');
      final scroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const Key('deep-save-report')), -180,
          scrollable: scroll);
      await tap('deep-save-report');
      await tester.runAsync(() => pendingSave!.timeout(const Duration(seconds: 10)));
      await tester.pumpAndSettle();
      await capture('05-saved');
      await tester.drag(scroll, const Offset(0, 550));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('deep-open-saved-report')), -180,
          scrollable: scroll);
      await tap('deep-open-saved-report');
      final loaded = await tester.runAsync(() =>
          pendingRead!.timeout(const Duration(seconds: 10)));
      expect(loaded!.processed, 400);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deep-saved-report')), findsOneWidget);
      expect(openings, 1);
      expect(workers, hasLength(4), reason: 'reopen never reruns an archive worker');
      await capture('06-reopened');
      await tap('deep-closed-trades');
      expect(find.textContaining('127.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    }, skip: fixturePath.isEmpty);
  }

  final render = Platform.environment['QUANT_NATIVE_RENDER'];
  for (final code in ['ar', 'en']) {
    testWidgets('render actual signed Quant run and fresh reopen in $code',
        (tester) async {
      stderr.writeln('native Quant $code: load fonts');
      final wire = jsonDecode(File(fixturePath).readAsStringSync()) as Map<String, dynamic>;
      final script = _script(code: wire['source'] as String, inputs: const {});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(() async {
        for (final language in ['ar', 'en']) {
          final font = File(Platform.environment['QUANT_${language.toUpperCase()}_FONT']!);
          await (FontLoader('QuantNativeEvidence-$language')
            ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())))).load().timeout(const Duration(seconds: 10));
        }
      });
      Zone.root.run(() => FlutterSecureStorage.setMockInitialValues({}));
      stderr.writeln('native Quant $code: mount app');
      Future<PreviewDeepReceipt?>? requestedReport;
      Future<List<QuantNativeSavedRun>>? requestedHistory;
      var archiveRuns = 0;
      var rejectSave = false;
      var readIssue = 0;
      const surface = ValueKey('quant-native-evidence');
      Finder keyed(String key) => find.byKey(ValueKey(key));
      Future<void> capture(String name, Finder anchor) async {
        await tester.ensureVisible(anchor);
        await tester.pumpAndSettle();
        expect(anchor.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(surface));
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1)
              .timeout(const Duration(seconds: 10));
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png)
                .timeout(const Duration(seconds: 10)))!;
            return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
          } finally {
            image.dispose();
          }
        });
        File('$render/$name-$code.png').writeAsBytesSync(bytes!);
      }
      Future<void> mount({bool recordDesk = false}) async {
        final store = QuantNativeReportStore();
        final desk = PreviewQuantWorkspace();
        final launcher = PreviewQuantNativeLauncher();
        addTearDown(desk.dispose);
        addTearDown(launcher.attach((context, scope, current) async {
          // Test-only signed synthetic boundary. The actual Desk, typed
          // launcher, native-entry route and receipt driver below are real.
          expect(scope.symbol, 'BTCUSDT');
          expect(scope.timeframeMs, period);
          expect(scope.interval, '1m');
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => Preview34QuantNativeEntry(
              scripts: [script, _script(id: 'other', code: source)],
              symbol: scope.symbol,
              interval: scope.interval,
              current: current,
              discover: (selected, token) {
                archiveRuns++;
                return Preview34DeepBacktestDriver.discover(
                  spotSymbol: scope.symbol, timeframeMs: scope.timeframeMs!,
                  script: selected, cancellation: token, current: current,
                  worker: () async => _SignedFixtureWorker(wire),
                );
              },
              // Use the real secure store through the test platform bridge.
              save: (s, receipt) {
                if (rejectSave) {
                  return Future<void>.error(const QuantNativeReportCapacity());
                }
                return Zone.root.run(() => store.save(symbol: scope.symbol,
                    timeframeMs: scope.timeframeMs!, script: s, receipt: receipt));
              },
              read: (s) {
                if (readIssue == 1) throw StateError('Synthetic storage failure');
                if (readIssue == 2) return Future<PreviewDeepReceipt?>.value();

                final pending = Zone.root.run(() =>
                  store.read(symbol: scope.symbol, timeframeMs: scope.timeframeMs!,
                    script: s));
                requestedReport = pending;
                return pending;
              },
            ),
          ));
          return PreviewQuantLaunch.opened;
        }, openHistory: (context, current) async {
          final pending = Zone.root.run(() => store.listForWorkspace([script]));
          requestedHistory = pending;
          final outcomes = await pending;
          if (!context.mounted || !current()) return PreviewQuantLaunch.unavailable;
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => Preview34QuantSavedRuns(runs: outcomes, current: current),
          ));
          return PreviewQuantLaunch.opened;
        }));
        await tester.pumpWidget(RepaintBoundary(
          key: surface,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(code),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
              code == 'ar' ? Brightness.dark : Brightness.light,
              fontFamily: 'QuantNativeEvidence-$code',
              fontFamilyFallback: [code == 'ar' ? 'QuantNativeEvidence-en' : 'QuantNativeEvidence-ar'],
            ),
            home: Preview34QuantWorkspaceScreen(
              workspace: desk, launcher: launcher, embedded: true,
              researchCurrent: () => () => true,
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(keyed('preview-quant-open-intent-receipt'), findsNothing);
        await tester.tap(keyed('quant-research-symbol'));
        await tester.pumpAndSettle();
        await tester.tap(keyed('quant-research-option-BTCUSDT'));
        await tester.pumpAndSettle();
        await tester.tap(keyed('quant-research-frame'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(keyed('quant-research-option-1m'));
        await tester.tap(keyed('quant-research-option-1m'));
        await tester.pumpAndSettle();
        final choose = keyed('quant-research-choose-strategy');
        if (recordDesk) await capture('native-desk', choose);
        await tester.tap(choose);
        await tester.pumpAndSettle();
      }
      await mount(recordDesk: true);
      await tester.tap(keyed('quant-native-strategy-native-test'));
      await tester.pumpAndSettle();
      expect(tester.widget<Semantics>(
          keyed('quant-native-strategy-state-native-test')).properties.selected,
        isTrue);
      expect(find.descendant(
        of: keyed('quant-native-strategy-native-test'),
        matching: find.byWidgetPredicate((widget) =>
          widget is PreviewGlyph && widget.glyph == Icons.check &&
          PreviewGlyph.supported.contains(widget.glyph))), findsOneWidget);
      expect(find.descendant(
        of: keyed('quant-native-strategy-native-test'),
        matching: find.text('Private title')), findsOneWidget);
      expect(find.text('✓ Private title'), findsNothing);
      // Selecting a strategy can automatically reopen its last result.
      // Wait for the actual storage operation, not just painted frames.
      expect(requestedReport, isNotNull);
      final initial = await tester.runAsync(() =>
        requestedReport!.timeout(const Duration(seconds: 10)));
      expect(initial, isNull);
      await tester.pumpAndSettle();
      final run = keyed('quant-native-run');
      expect(tester.widget<PreviewAction>(run).onPressed, isNotNull);
      await tester.tap(run);
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyed('deep-period-all'));
      await tester.tap(keyed('deep-period-all'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyed('deep-run'));
      await tester.tap(keyed('deep-run'));
      await tester.pumpAndSettle();
      stderr.writeln('native Quant $code: read stored receipt');
      // Channel completion may be scheduled on the real Dart event loop.
      // Do not await that completion while the widget clock is frozen.
      final report = await tester.runAsync(() =>
        _read(QuantNativeReportStore(), script: script)
          .timeout(const Duration(seconds: 10)));
      await tester.pumpAndSettle();
      expect(report?.processed, 400);
      expect(report?.broker?.closedTrades, 24);
      expect(report?.broker?.equityCurve, hasLength(256));
      stderr.writeln('native Quant $code: capture executed route');
      await capture('native-run', keyed('deep-run-status'));
      final back = keyed('deep-back');
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      await tester.tap(keyed('quant-native-back'));
      await tester.pumpAndSettle();
      final savedPine = keyed('quant-research-saved-pine');
      await tester.ensureVisible(savedPine);
      await tester.tap(savedPine);
      await tester.pumpAndSettle();
      expect(requestedHistory, isNotNull);
      final history = await tester.runAsync(() =>
        requestedHistory!.timeout(const Duration(seconds: 10)));
      await tester.pumpAndSettle();
      expect(history, hasLength(1));
      final stored = history!.single;
      expect(stored.receipt.sha256, report!.sha256);
      expect(stored.symbol, 'BTCUSDT');
      expect(stored.interval, '1m');
      expect(stored.receipt.broker!.closedTrades, 24);
      expect(archiveRuns, 1, reason: 'History must not attach an archive or rerun Pine');
      expect(keyed('quant-native-saved-runs'), findsOneWidget);
      await tester.ensureVisible(keyed('quant-saved-run-open-0'));
      await tester.tap(keyed('quant-saved-run-open-0'));
      await tester.pumpAndSettle();
      expect(keyed('deep-equity-curve'), findsOneWidget);
      expect(find.text(stored.receipt.sha256), findsNothing);
      await capture('native-history', keyed('deep-equity-curve'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      requestedReport = null;
      await mount();
      final closed = find.text(code == 'ar' ? 'الصفقات المغلقة: 24' : 'Closed trades: 24');
      expect(closed, findsNothing);
      await tester.tap(keyed('quant-native-strategy-native-test'));
      await tester.pumpAndSettle();
      expect(requestedReport, isNotNull);
      final loaded = await tester.runAsync(() =>
        requestedReport!.timeout(const Duration(seconds: 10)));
      expect(loaded?.sha256, report.sha256);
      await tester.pumpAndSettle();
      stderr.writeln('native Quant $code: capture reopened route');
      await capture('native-reopen', closed);
      expect(keyed('quant-native-result-summary'), findsOneWidget);
      final start = report.window.start.toUtc().toIso8601String();
      final end = report.window.end.toUtc().toIso8601String();
      expect(find.descendant(of: keyed('quant-native-window-start'),
        matching: find.bySemanticsLabel(start)), findsOneWidget);
      expect(find.descendant(of: keyed('quant-native-window-end'),
        matching: find.bySemanticsLabel(end)), findsOneWidget);
      expect(find.text('$start → $end'), findsNothing);
      expect(find.text(report.sha256), findsNothing);
      expect(keyed('quant-native-advanced-audit'), findsNothing);
      final drawdownToggle = keyed('deep-curve-select-drawdown');
      await tester.ensureVisible(drawdownToggle);
      await tester.pumpAndSettle();
      await tester.tap(drawdownToggle);
      await tester.pumpAndSettle();
      final curve = keyed('deep-drawdown-curve');
      expect(curve, findsOneWidget);
      await tester.ensureVisible(curve);
      await tester.pumpAndSettle();
      await tester.tap(curve);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(keyed('deep-equity-sample')).data,
          contains('Z · '));
      await capture('native-drawdown', curve);
      rejectSave = true;
      await tester.ensureVisible(keyed('quant-native-run'));
      await tester.tap(keyed('quant-native-run'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyed('deep-period-all'));
      await tester.tap(keyed('deep-period-all'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyed('deep-run'));
      await tester.tap(keyed('deep-run'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('deep-back'));
      await tester.pumpAndSettle();
      final unsaved = find.text(code == 'ar'
          ? 'نتيجة التشغيل الحالية · غير محفوظة' : 'Current run · not saved');
      expect(closed, findsOneWidget);
      expect(unsaved, findsOneWidget);
      expect(find.text(code == 'ar'
          ? 'النتيجة الموثّقة المحفوظة' : 'Saved verified result'), findsNothing);
      final unchanged = await tester.runAsync(() =>
        _read(QuantNativeReportStore(), script: script)
            .timeout(const Duration(seconds: 10)));
      expect(unchanged?.sha256, report.sha256);
      await capture('native-unsaved-capacity', unsaved);
      final reload = keyed('quant-native-reopen');
      final notice = keyed('quant-native-reload-notice');
      for (final failure in [1, 2]) {
        readIssue = failure;
        await tester.ensureVisible(reload);
        await tester.tap(reload);
        await tester.pumpAndSettle();
        expect(notice, findsOneWidget);
        expect(unsaved, findsOneWidget);
        expect(closed, findsOneWidget);
        expect(keyed('quant-native-same-run-curve'), findsOneWidget);
        if (failure == 1) await capture('native-reload-retained', notice);
      }


      final fingerprints = keyed('quant-native-market-provenance');
      await tester.ensureVisible(fingerprints);
      await tester.tap(fingerprints);
      await tester.pumpAndSettle();
      expect(keyed('quant-native-advanced-audit'), findsOneWidget);
      final provenance = report.marketProvenance!;
      final fields = tester.widgetList<SelectableText>(
        find.byType(SelectableText),
      );
      expect(fields.any((f) => f.data == report.sha256 &&
          f.textDirection == TextDirection.ltr), isTrue);
      expect(fields.any((f) => f.data == provenance.archiveSha256 &&
          f.textDirection == TextDirection.ltr), isTrue);
      expect(fields.any((f) => f.data == provenance.marketSha256 &&
          f.textDirection == TextDirection.ltr), isTrue);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      readIssue = 0;
      requestedReport = null;
      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await tester.pumpAndSettle();
      final recovered = await tester.runAsync(() =>
          requestedReport!.timeout(const Duration(seconds: 10)));
      expect(recovered?.sha256, unchanged?.sha256);
      await tester.pumpAndSettle();
      expect(unsaved, findsNothing);
      expect(notice, findsNothing);
      expect(find.text(code == 'ar'
          ? 'النتيجة الموثّقة المحفوظة' : 'Saved verified result'), findsOneWidget);
      final other = keyed('quant-native-strategy-other');
      await tester.ensureVisible(other);
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(closed, findsNothing);
      final otherReceipt = await tester.runAsync(() =>
          requestedReport!.timeout(const Duration(seconds: 10)));
      expect(otherReceipt, isNull);
      expect(keyed('quant-native-same-run-curve'), findsNothing);

    }, skip: render == null || fixturePath.isEmpty);
  }

  test('native interrupted save leaves prior report recoverable', () async {
    final disk = FaultRecords();
    QuantNativeReportStore open() => QuantNativeReportStore(storage: disk);
    final initial = _result();
    await _save(open(), initial);
    final old = disk.data;
    disk.unreadable = true;
    await expectLater(_save(open(), _result(points:false)), throwsStateError);
    disk.unreadable = false;
    disk.interrupted = true;
    await expectLater(_save(open(), _result(points:false)), throwsStateError);
    expect(disk.data, old);
    disk.interrupted = false;
    expect((await _read(open()))!.broker!.equityCurve, hasLength(3));
    await _save(open(), _result(points:false));
    expect((await _read(open()))!.broker!.equityCurve, isEmpty);
  });

  test('reopens only the same symbol, frame, source and input revision', () async {
    final store = QuantNativeReportStore();
    final fixture = _result();
    expect(await _read(store), isNull);
    await _save(store, fixture);
    final fresh = QuantNativeReportStore();
    final saved = (await _read(fresh))!;
    expect(saved.sha256, fixture.sha256);
    expect(saved.processed, 3);
    expect(saved.window, fixture.window);
    expect(saved.broker!.equityCurve, fixture.broker!.equityCurve);
    expect(saved.marketProvenance!.marketSha256, 'b' * 64);
    expect(await _read(fresh, symbol: 'ETHUSDT'), isNull);
    expect(await _read(fresh, frame: 5 * period), isNull);
    expect(await _read(fresh, script: _script(code: '$source\nplot(close)')), isNull);
    expect(await _read(fresh, script: _script(inputs: {'x': 3, 'y': true})), isNull);
    expect(await _read(fresh, script: _script(inputs: {'y': true, 'x': 2})), isNotNull);
    final record = (await storage.read(key: QuantNativeReportStore.storageKey))!;
    expect(record, isNot(contains('Private')));
    expect(record, isNot(contains('BTCUSDT')));
  });

  test('migrates one report and serializes four independent results', () async {
    final store = QuantNativeReportStore();
    await _save(store, _result());
    final stored = (await storage.read(key: QuantNativeReportStore.storageKey))!;
    final v2 = jsonDecode(jsonDecode(stored)['body'] as String) as Map;
    final initial = jsonEncode((v2['reports'] as List).single);
    await storage.write(key: QuantNativeReportStore.storageKey, value: jsonEncode({
      'body': initial, 'sha256': sha256.convert(utf8.encode(initial)).toString(),
    }));
    expect((await _read(store))!.broker!.equityCurve, hasLength(3));

    Future<void> saveRevision(int revision) => QuantNativeReportStore().save(
      symbol: 'BTCUSDT', timeframeMs: period,
      script: _script(inputs: {'x': revision}), receipt: _result(points: false),
    );
    await Future.wait([saveRevision(1), saveRevision(2), saveRevision(3)]);
    final beforeLimit = await storage.read(key: QuantNativeReportStore.storageKey);
    await expectLater(saveRevision(4), throwsA(isA<QuantNativeReportCapacity>()));
    expect(await storage.read(key: QuantNativeReportStore.storageKey), beforeLimit);

    final last = QuantNativeReportStore();
    expect((await _read(last))!.broker!.equityCurve, hasLength(3));
    for (final revision in [1, 2, 3]) {
      final result = await _read(last, script: _script(inputs: {'x': revision}));
      expect(result!.broker!.equityCurve, isEmpty);
    }
    expect(await _read(last, script: _script(inputs: {'x': 4})), isNull);
    await _save(last, _result(points: false)); // Same scope replaces at capacity.
    expect((await _read(last))!.broker!.equityCurve, isEmpty);
  });

  test('rejects broken receipts and damaged storage without inventing curves', () async {
    final store = QuantNativeReportStore();
    await _save(store, _result(points: false));
    for (final result in [_result(provenance: false), _result(malformed: true)]) {
      await expectLater(_save(store, result), throwsFormatException);
      expect((await _read(store))!.broker!.equityCurve, isEmpty);
    }
    final raw = (await storage.read(key: QuantNativeReportStore.storageKey))!;
    final record = jsonDecode(raw) as Map;
    record['body'] = (record['body'] as String).replaceFirst('103.00', '999.00');
    await storage.write(key: QuantNativeReportStore.storageKey, value: jsonEncode(record));
    await expectLater(_read(store), throwsFormatException);
  });
}
