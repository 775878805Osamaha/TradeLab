import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_entry.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/preview_host_backtest_control.dart';

Finder k(String value) => find.byKey(ValueKey(value));

PreviewDeepCoverage mounted({int budget = 1000}) => PreviewDeepCoverage(
      symbol: 'BINANCE:BTCUSDT',
      timeframe: '1D',
      firstUtc: DateTime.utc(2025, 3, 31),
      endUtc: DateTime.utc(2026, 3, 31),
      interval: const Duration(days: 1),
      candles: 365,
      maxRunBars: budget,
    );

class _Driver implements PreviewDeepDriver {
  _Driver(this.coverage);
  @override
  final PreviewDeepCoverage coverage;
  late PreviewDeepWindow request;
  late PreviewDeepCancellation cancellation;
  late ValueChanged<int> processed;
  final result = Completer<PreviewDeepReceipt>();
  int starts = 0;

  @override
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  }) {
    request = window;
    this.cancellation = cancellation;
    processed = onProcessed;
    starts++;
    return result.future;
  }

  void finish({int? bars, PreviewDeepBrokerSummary? broker,
    PreviewDeepMarketProvenance? marketProvenance}) => result.complete(
        PreviewDeepReceipt(
          window: request,
          processed: bars ?? coverage.barsIn(request)!,
          sha256: 'a' * 64,
          broker: broker,
          marketProvenance: marketProvenance,
        ),
      );
}

class _PauseControl implements PreviewHostBacktestControl {
  @override
  var pause = PreviewHostPause.running;
  @override
  final result = Completer<Map<String, Object?>>().future;
  @override
  bool requestPause(bool paused) {
    pause = paused ? PreviewHostPause.requestingPause : PreviewHostPause.requestingResume;
    return true;
  }
}

class _PreflightDriver extends _Driver implements PreviewDeepPreflightSource {
  _PreflightDriver(super.coverage);
  final answer = Completer<PreviewDeepVerifiedPreflight?>();
  Object? selected;
  PreviewDeepCancellation? token;

  @override
  Future<PreviewDeepVerifiedPreflight?> preflight({
    required Object horizon,
    DateTime? customStart,
    DateTime? end,
    required PreviewDeepCancellation cancellation,
  }) {
    selected = horizon;
    token = cancellation;
    return answer.future;
  }
}

Future<void> pump(
  WidgetTester tester, {
  PreviewDeepDriver? driver,
  Locale locale = const Locale('en'),
  ValueChanged<PreviewDeepReceipt>? onVerified,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(420, 1050);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final fontPath = Platform.environment[locale.languageCode == 'ar'
      ? 'TRADELAB_DEEP_EVIDENCE_ARABIC_FONT' : 'TRADELAB_DEEP_EVIDENCE_FONT']
      ?? Platform.environment['TRADELAB_DEEP_EVIDENCE_FONT'];
  var theme = preview34Theme(Brightness.light);
  if (fontPath != null) {
    await (FontLoader('DeepEvidence')..addFont(Future.value(
      ByteData.sublistView(File(fontPath).readAsBytesSync()),
    ))).load();
    theme = theme.copyWith(textTheme: theme.textTheme.apply(fontFamily:'DeepEvidence'));
  }
  await tester.pumpWidget(RepaintBoundary(
    key: const Key('deep-result-evidence'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme,
      home: PreviewDeepBacktest(driver: driver, onVerified: onVerified),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> captureEvidence(WidgetTester tester, {
  String variable = 'TRADELAB_DEEP_EVIDENCE',
}) async {
  final path = Platform.environment[variable];
  if (path == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(k('deep-result-evidence'));
  final data = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio:1);
    try {
      return await image.toByteData(format:ui.ImageByteFormat.png);
    } finally {
      image.dispose();
    }
  });
  File(path).writeAsBytesSync(data!.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes));
}

void main() {
  for (final language in ['en', 'ar']) {
    testWidgets('Quant selects, runs and reopens the scoped strategy in $language',
        (tester) async {
      final script = PineWorkspaceScript(id: 'saved', title: 'Saved Pine',
          kind: PineLaneKind.strategy, source: 'strategy("Test")');
      final other = PineWorkspaceScript(id: 'other', title: 'Other Pine',
          kind: PineLaneKind.strategy, source: 'strategy("Other")');
      final indicator = PineWorkspaceScript(id: 'indicator', title: 'Indicator',
          kind: PineLaneKind.indicator, source: 'indicator("Test")');
      final driver = _Driver(mounted());
      final store = <String, PreviewDeepReceipt>{};
      var acquisitions = 0;
      Future<void> mountEntry() async {
        await tester.pumpWidget(MaterialApp(
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: preview34Theme(Brightness.light),
          home: Preview34QuantNativeEntry(
            scripts: [script, other, indicator],
            symbol: 'BTCUSDT', interval: '1D', current: () => true,
            discover: (s, token) async {
              acquisitions++;
              expect(s, same(script));
              expect(token.requested, isFalse);
              return driver;
            },
            save: (s, receipt) async { store[s.id] = receipt; },
            read: (s) async => store[s.id],
          ),
        ));
        await tester.pumpAndSettle();
      }

      await mountEntry();
      expect(k('quant-native-strategy-indicator'), findsNothing);
      expect(k('quant-native-run'), findsNothing);
      await tester.tap(k('quant-native-strategy-saved'));
      await tester.pump();
      await tester.tap(k('quant-native-run'));
      await tester.pumpAndSettle();
      expect(acquisitions, 1);
      await tester.ensureVisible(k('deep-run'));
      await tester.tap(k('deep-run'));
      await tester.pump();
      expect(driver.starts, 1);
      driver.finish(broker: PreviewDeepBrokerSummary(
        fills: 48, closedTrades: 24, equity: '10', netProfit: '1',
        openProfit: '0', maxDrawdown: '1',
        equityCurve: [
          (openMs: driver.request.start.millisecondsSinceEpoch, equity: 9.0, drawdown: 0.0),
          (openMs: driver.request.end.millisecondsSinceEpoch - 86400000,
           equity: 10.0, drawdown: 0.0),
        ],
      ));
      await tester.pumpAndSettle();
      expect(store.keys, ['saved']);
      final receipt = store[script.id]!;
      expect(receipt.broker?.closedTrades, 24);
      // Deep Backtesting uses a custom chrome action, not a Material
      // BackButton. Use the same control in both locales.
      final back = k('deep-back');
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(k('quant-native-strategy-saved'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await mountEntry();
      await tester.tap(k('quant-native-strategy-other'));
      await tester.pump();
      expect(find.text('Closed trades: 24'), findsNothing);
      expect(find.text('الصفقات المغلقة: 24'), findsNothing);
      await tester.tap(k('quant-native-strategy-saved'));
      await tester.pump();
      expect(find.text(language == 'ar' ? 'الصفقات المغلقة: 24' : 'Closed trades: 24'),
          findsOneWidget);
      // The full UTC window can move the curve below the initial viewport.
      // Reach it through the actual report scroll, not a larger test surface.
      final curveFinder = k('quant-native-same-run-curve');
      final reportScroll = find.descendant(
        of: find.byType(Preview34QuantNativeEntry),
        matching: find.byWidgetPredicate((widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down),
      ).first;
      await tester.scrollUntilVisible(curveFinder, 160, scrollable: reportScroll);
      await tester.pumpAndSettle();
      expect(curveFinder.hitTestable(), findsOneWidget);
      final curve = tester.widget<PreviewDeepEquityCurve>(curveFinder);
      expect(curve.points, same(receipt.broker!.equityCurve));
      expect(acquisitions, 1);
    });
  }

  for (final language in ['en', 'ar']) {
    testWidgets('shows exact read-only window coverage in $language', (tester) async {
      final driver = _PreflightDriver(mounted(budget: 200));
      await pump(tester, driver: driver, locale: Locale(language));
      expect(driver.selected, isNull);
      await tester.ensureVisible(k('deep-preflight'));
      await tester.tap(k('deep-preflight'));
      await tester.pump();
      expect(driver.selected, 1);
      expect(driver.starts, 0);
      driver.answer.complete(PreviewDeepVerifiedPreflight(
        start: driver.coverage.firstUtc,
        end: driver.coverage.endUtc,
        candles: 365,
        coveredCandles: 365,
        exceedsBarBudget: true,
      ));
      await tester.pumpAndSettle();
      expect(find.text(language == 'ar'
          ? 'المطلوب: 365 · المتاح: 365 · الناقص: 0'
          : 'Requested: 365 · Covered: 365 · Missing: 0'), findsOneWidget);
      expect(find.text(language == 'ar'
          ? 'تتجاوز الفترة سقف 200 شمعة.'
          : 'Window exceeds the 200-candle limit.'), findsOneWidget);
      expect(driver.starts, 0);
    });
  }

  test('custom UTC minutes are exact and keep the date-only midnight default', () {
    expect(previewDeepUtcMinute('2026-03-01'), DateTime.utc(2026, 3));
    expect(previewDeepUtcMinute('2026-03-01T04:05'), DateTime.utc(2026, 3, 1, 4, 5));
    expect(previewDeepUtcMinute('٢٠٢٦-٠٣-٠١ ٠٤:٠٥'), DateTime.utc(2026, 3, 1, 4, 5));
    expect(previewDeepUtcMinute('۲۰۲۶-۰۳-۰۱ ۰۴:۰۵'), DateTime.utc(2026, 3, 1, 4, 5));
    for (final bad in [
      '2026-02-29 12:00', '2026-03-01 24:00', '2026-03-01 12:60',
      '2026-03-01 4:05', '2026-03-01 04:05:00', '2026-03-01 04:05Z',
    ]) {
      expect(previewDeepUtcMinute(bad), isNull, reason: bad);
    }
  });

  testWidgets('outside archive shows exact grid count but cannot dispatch', (tester) async {
    final coverage = PreviewDeepCoverage(
      symbol: 'BINANCE:BTCUSDT', timeframe: '5m',
      firstUtc: DateTime.utc(2026, 3, 1),
      endUtc: DateTime.utc(2026, 3, 2),
      interval: const Duration(minutes: 5), candles: 288, maxRunBars: 100000,
    );
    final driver = _Driver(coverage);
    await pump(tester, driver: driver);
    await tester.ensureVisible(k('deep-period-custom'));
    await tester.tap(k('deep-period-custom'));
    await tester.pump();
    await tester.enterText(k('deep-custom-start'), '2026-02-28 23:30');
    await tester.enterText(k('deep-custom-end'), '2026-03-01 00:30');
    await tester.pumpAndSettle();
    expect(find.textContaining('Requested candles: 12'), findsOneWidget);
    final estimate = tester.widget<PreviewRow>(k('deep-local-window-bounds'));
    expect(estimate.subtitle, 'Within archive bounds: 6 · Outside: 6');
    expect(k('deep-preflight-result'), findsNothing);
    expect(tester.widget<PreviewAction>(k('deep-run')).onPressed, isNull);
    expect(driver.starts, 0);
  });

  test('mounted overlap never fabricates coverage or adjusts the grid', () {
    final coverage = mounted(budget: 4);
    final first = coverage.firstUtc;
    final end = coverage.endUtc;
    const day = Duration(days: 1);
    expect(
      coverage.selectableMountedOverlap((
        start: first.subtract(day), end: first.add(day),
      )),
      (start: first, end: first.add(day)),
    );
    expect(
      coverage.selectableMountedOverlap((
        start: end.subtract(day), end: end.add(day),
      )),
      (start: end.subtract(day), end: end),
    );
    for (final invalid in [
      (start: first.subtract(day), end: first),
      (start: first, end: first.add(day)),
      (start: first.subtract(day), end: first.add(day * 5)),
      (start: first.subtract(day), end: first.add(const Duration(hours: 23))),
    ]) {
      expect(coverage.selectableMountedOverlap(invalid), isNull);
    }
    final offset = PreviewDeepCoverage(
      symbol: 'BINANCE:BTCUSDT', timeframe: '5m',
      firstUtc: DateTime.utc(2026, 3, 1, 0, 0, 15),
      endUtc: DateTime.utc(2026, 3, 1, 0, 10, 15),
      candles: 2, maxRunBars: 2, interval: const Duration(minutes: 5),
    );
    expect(offset.selectableMountedOverlap((
      start: DateTime.utc(2026, 2, 28, 23, 55, 15),
      end: offset.endUtc,
    )), isNull, reason: 'Custom minute fields must not round seconds away.');
  });

  for (final language in ['ar', 'en']) {
    testWidgets('selects only the explicitly chosen archive overlap in $language', (tester) async {
      final coverage = PreviewDeepCoverage(
        symbol: 'BINANCE:BTCUSDT', timeframe: '5m',
        firstUtc: DateTime.utc(2026, 3, 1),
        endUtc: DateTime.utc(2026, 3, 2),
        interval: const Duration(minutes: 5), candles: 288, maxRunBars: 100000,
      );
      final driver = _PreflightDriver(coverage);
      await pump(tester, driver: driver, locale: Locale(language));
      tester.view.physicalSize = const Size(320, 760);
      await tester.pumpAndSettle();
      // This page uses a lazy ListView. At phone width controls below the
      // custom fields may not exist until the user scrolls to them.
      final list = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ).first;
      Future<void> revealFromTop(Finder target) async {
        final position = tester.state<ScrollableState>(list).position;
        position.jumpTo(position.minScrollExtent);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(target, 160, scrollable: list);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
      }
      await revealFromTop(k('deep-period-custom'));
      await tester.tap(k('deep-period-custom'));
      await tester.pumpAndSettle();
      final isAr = language == 'ar';
      await revealFromTop(k('deep-custom-start'));
      await tester.enterText(k('deep-custom-start'),
          isAr ? '٢٠٢٦-٠٢-٢٨ ٢٣:٣٠' : '2026-02-28 23:30');
      await revealFromTop(k('deep-custom-end'));
      await tester.enterText(k('deep-custom-end'),
          isAr ? '٢٠٢٦-٠٣-٠١ ٠٠:٣٠' : '2026-03-01 00:30');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final cta = k('deep-select-mounted-overlap');
      await revealFromTop(cta);
      expect(tester.widget<PreviewAction>(cta).label,
          isAr ? 'اختيار الجزء داخل حدود الأرشيف' : 'Select the part within the archive');
      await revealFromTop(k('deep-preflight'));
      await tester.tap(k('deep-preflight'));
      await tester.pumpAndSettle();
      expect(driver.token!.requested, isFalse);
      await revealFromTop(cta);
      await tester.tap(cta);
      await tester.pumpAndSettle();
      expect(driver.token!.requested, isTrue);
      expect(driver.starts, 0);
      await revealFromTop(k('deep-custom-start'));
      final start = tester.widget<TextField>(k('deep-custom-start')).controller!.text;
      await revealFromTop(k('deep-custom-end'));
      final end = tester.widget<TextField>(k('deep-custom-end')).controller!.text;
      expect((start, end), ('2026-03-01 00:00', '2026-03-01 00:30'));
      final exactCount = find.textContaining(
        isAr ? 'الشموع المطلوبة: 6' : 'Requested candles: 6',
      );
      await revealFromTop(exactCount);
      expect(exactCount, findsOneWidget);
      await revealFromTop(k('deep-preflight'));
      expect(cta, findsNothing);
      driver.answer.complete(PreviewDeepVerifiedPreflight(
        start: DateTime.utc(2026, 2, 28, 23, 30),
        end: DateTime.utc(2026, 3, 1, 0, 30),
        candles: 12, coveredCandles: 6, exceedsBarBudget: false,
      ));
      await tester.pumpAndSettle();
      await revealFromTop(k('deep-preflight'));
      expect(k('deep-preflight-result'), findsNothing);
      expect(driver.starts, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('intraday custom time does not snap and edits retire stale preflight', (tester) async {
    final driver = _PreflightDriver(PreviewDeepCoverage(
      symbol: 'BINANCE:BTCUSDT', timeframe: '5m',
      firstUtc: DateTime.utc(2026, 3, 1),
      endUtc: DateTime.utc(2026, 3, 2),
      interval: const Duration(minutes: 5), candles: 288, maxRunBars: 100000,
    ));
    await pump(tester, driver: driver);
    await tester.ensureVisible(k('deep-period-custom'));
    await tester.tap(k('deep-period-custom'));
    await tester.pump();
    await tester.enterText(k('deep-custom-start'), '2026-03-01 04:06');
    await tester.enterText(k('deep-custom-end'), '2026-03-01 04:20');
    await tester.pump();
    expect(tester.widget<PreviewAction>(k('deep-run')).onPressed, isNull);
    await tester.enterText(k('deep-custom-start'), '2026-03-01 04:05');
    await tester.pump();
    expect(find.textContaining('Requested candles: 3'), findsOneWidget);
    await tester.ensureVisible(k('deep-preflight'));
    await tester.tap(k('deep-preflight'));
    await tester.pump();
    expect(driver.selected, 'custom');
    await tester.enterText(k('deep-custom-end'), '2026-03-01 04:25');
    await tester.pump();
    expect(driver.token?.requested, isTrue);
    driver.answer.complete(PreviewDeepVerifiedPreflight(
      start: DateTime.utc(2026, 3, 1, 4, 5),
      end: DateTime.utc(2026, 3, 1, 4, 20),
      candles: 3, coveredCandles: 3, exceedsBarBudget: false,
    ));
    await tester.pumpAndSettle();
    expect(k('deep-preflight-result'), findsNothing);
    expect(find.textContaining('Requested candles: 4'), findsOneWidget);
    expect(driver.starts, 0);
  });

  testWidgets('changing the selected window discards a late preflight', (tester) async {
    final driver = _PreflightDriver(mounted());
    await pump(tester, driver: driver);
    await tester.ensureVisible(k('deep-preflight'));
    await tester.tap(k('deep-preflight'));
    await tester.pump();
    await tester.ensureVisible(k('deep-period-oneMonth'));
    await tester.tap(k('deep-period-oneMonth'));
    await tester.pump();
    expect(driver.token?.requested, isTrue);
    driver.answer.complete(PreviewDeepVerifiedPreflight(
      start: driver.coverage.firstUtc,
      end: driver.coverage.endUtc,
      candles: 365,
      coveredCandles: 365,
      exceedsBarBudget: false,
    ));
    await tester.pumpAndSettle();
    expect(k('deep-preflight-result'), findsNothing);
    expect(driver.starts, 0);
  });

  for (final ar in [false, true]) {
    testWidgets('Preview observes each attached pause and resume state ar=$ar', (tester) async {
    final driver = _Driver(mounted());
    await pump(tester, driver: driver, locale: Locale(ar ? 'ar' : 'en'));
    await tester.tap(k('deep-run'));
    await tester.pump();
    expect(k('deep-pause'), findsNothing);
    final control = _PauseControl();
    driver.cancellation.bindPause(control);
    driver.processed(256);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(ar ? 'إيقاف مؤقت' : 'Pause'), findsOneWidget);
    await tester.tap(k('deep-pause'));
    await tester.pump();
    expect(find.text(ar ? 'طلب الإيقاف المؤقت…' : 'Pausing…'), findsOneWidget);
    await tester.ensureVisible(k('deep-run-status'));
    expect(find.text(ar ? 'طلب الإيقاف المؤقت؛ بانتظار العامل'
        : 'Pause requested; awaiting worker'), findsOneWidget);
    expect(tester.widget<PreviewAction>(k('deep-pause')).onPressed, isNull);
    control.pause = PreviewHostPause.paused;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(ar ? 'استئناف' : 'Resume'), findsOneWidget);
    expect(find.text(ar ? 'متوقف مؤقتًا عند نقطة معالجة مؤكدة'
        : 'Paused at a confirmed boundary'), findsOneWidget);
    if (ar) await captureEvidence(tester, variable: 'TRADELAB_DEEP_PAUSED_EVIDENCE');
    await tester.tap(k('deep-pause'));
    await tester.pump();
    expect(find.text(ar ? 'طلب الاستئناف…' : 'Resuming…'), findsOneWidget);
    expect(tester.widget<PreviewAction>(k('deep-pause')).onPressed, isNull);
    control.pause = PreviewHostPause.running;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(ar ? 'إيقاف مؤقت' : 'Pause'), findsOneWidget);
    await tester.tap(k('deep-cancel'));
    await tester.pump();
    expect(k('deep-pause'), findsNothing);
    expect(driver.cancellation.requestPause(false), isFalse);
    driver.finish();
    await tester.pumpAndSettle();
    expect(k('deep-pause'), findsNothing);
    });
  }

  test('UTC preserves month ends and rejects out-of-coverage or invalid dates',
      () {
    final c = mounted();
    final month = c.forPeriod(PreviewDeepPeriod.oneMonth)!;
    expect(month.start, DateTime.utc(2026, 2, 28));
    expect(c.barsIn(month), 31);
    expect(c.barsIn(c.forPeriod(PreviewDeepPeriod.oneYear)!), 365);
    expect(c.barsIn(c.forPeriod(PreviewDeepPeriod.tenYears)!), isNull);
    expect(c.barsIn(c.forPeriod(PreviewDeepPeriod.all)!), 365);
    expect(previewDeepUtcDay('2024-02-29'), DateTime.utc(2024, 2, 29));
    expect(previewDeepUtcDay('2025-02-29'), isNull);
    expect(
      c.forPeriod(PreviewDeepPeriod.custom,
          from: '2026-01-01', until: '2025-01-01'),
      isNull,
    );
    expect(
      () => PreviewDeepCoverage(
        symbol: 'X',
        timeframe: '1D',
        firstUtc: DateTime.utc(2026, 1, 1),
        endUtc: DateTime.utc(2026, 1, 3),
        interval: const Duration(days: 1),
        candles: 1,
        maxRunBars: 10,
      ),
      throwsFormatException,
    );
  });

  testWidgets('only a verified result presents 100% and its equity plot',
      (tester) async {
    final driver = _Driver(mounted());
    await pump(tester, driver: driver);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    final count = driver.coverage.barsIn(driver.request)!;
    driver.processed(count);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(k('deep-run-progress'), 180);
    expect(find.text('Awaiting the final receipt'), findsOneWidget);
    expect(k('deep-equity-curve'), findsNothing);
    driver.finish(
        broker: PreviewDeepBrokerSummary(
      fills: 5,
      closedTrades: 2,
      equity: '103',
      netProfit: '3',
      openProfit: '0',
      maxDrawdown: '1',
      monthlyRisk: (
        count: 2,
        firstUtcMs: DateTime.utc(2025, 4).millisecondsSinceEpoch,
        endUtcMs: DateTime.utc(2025, 6).millisecondsSinceEpoch,
        sharpe: -0.0166666667,
        sortino: -0.02318382889,
      ),
      equityCurve: [
        (openMs: driver.request.start.millisecondsSinceEpoch, equity: 100, drawdown: 0),
        (
          openMs: driver.request.start.add(const Duration(days: 5)).millisecondsSinceEpoch,
          equity: 101.25,
          drawdown: .75,
        ),
        (
          openMs: driver.request.end
              .subtract(driver.coverage.interval)
              .millisecondsSinceEpoch,
          equity: 103,
          drawdown: 0,
        ),
      ],
    ));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await tester.scrollUntilVisible(k('deep-equity-curve'), 160);
    expect(k('deep-equity-curve'), findsOneWidget);
    expect(find.text('Samples from the completed run · UTC'), findsOneWidget);
    await tester.ensureVisible(k('deep-equity-sample'));
    await tester.pumpAndSettle();
    final plot = tester.getRect(k('deep-equity-curve'));
    await tester.tapAt(Offset(plot.left + plot.width * .11, plot.center.dy));
    await tester.pumpAndSettle();
    // Sparse time positions, not sample list offsets, govern selection.
    expect(find.text('2025-04-05T00:00:00.000Z · 101.25'), findsOneWidget);
    await tester.dragFrom(
      Offset(plot.left + plot.width * .11, plot.center.dy),
      Offset(plot.width * .8, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('2026-03-30T00:00:00.000Z · 103.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(k('deep-curve-select-drawdown'));
    await tester.tap(k('deep-curve-select-drawdown'));
    await tester.pumpAndSettle();
    expect(k('deep-equity-curve'), findsNothing);
    expect(find.text('Loss from the running bar-close equity peak · UTC'), findsOneWidget);
    await tester.ensureVisible(k('deep-equity-sample'));
    final riskPlot = tester.getRect(k('deep-drawdown-curve'));
    await tester.tapAt(Offset(riskPlot.left + riskPlot.width * .11, riskPlot.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('2025-04-05T00:00:00.000Z · 0.75'), findsOneWidget);
    expect(find.text('Max bar-close drawdown'), findsOneWidget);
    await captureEvidence(tester);
    await tester.ensureVisible(k('deep-curve-select-equity'));
    await tester.tap(k('deep-curve-select-equity'));
    await tester.pumpAndSettle();
    expect(find.text('2025-04-05T00:00:00.000Z · 101.25'), findsOneWidget);
    final monthly = k('deep-monthly-risk');
    await tester.scrollUntilVisible(monthly, 120);
    await tester.tap(monthly);
    await tester.pumpAndSettle();
    expect(find.text('2025-04-01 — 2025-06-01 UTC'), findsOneWidget);
    expect(find.text('-0.0167'), findsOneWidget);
    expect(find.text('-0.0232'), findsOneWidget);
    await captureEvidence(tester, variable: 'TRADELAB_DEEP_MONTHLY_EVIDENCE');
  });

  testWidgets('Strategy Tester opens honest no-archive route', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: const Scaffold(body: Preview34StrategyResults(lanes: [])),
    ));
    await tester.tap(k('strategy-deep-backtest'));
    await tester.pumpAndSettle();
    expect(find.text('Deep Backtesting'), findsOneWidget);
    expect(find.textContaining('No verified local archive is mounted'),
        findsOneWidget);
    expect(tester.widget<PreviewAction>(k('deep-run')).onPressed, isNull);
  });

  testWidgets('unsupported horizon and budget do not dispatch; custom UTC does',
      (tester) async {
    final driver = _Driver(mounted(budget: 50));
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    expect(find.textContaining('Closed candles: 365'), findsOneWidget);
    expect(find.textContaining('exceeds the run budget'), findsOneWidget);
    expect(tester.widget<PreviewAction>(k('deep-run')).onPressed, isNull);
    await tester.tap(k('deep-period-tenYears'));
    await tester.pumpAndSettle();
    expect(find.textContaining('outside coverage'), findsOneWidget);
    expect(driver.starts, 0);
    await tester.tap(k('deep-period-custom'));
    await tester.pumpAndSettle();
    await tester.enterText(k('deep-custom-start'), '2026-02-28');
    await tester.enterText(k('deep-custom-end'), '2026-03-02');
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewAction>(k('deep-run')).onPressed, isNotNull);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    expect(driver.request,
        (start: DateTime.utc(2026, 2, 28), end: DateTime.utc(2026, 3, 2)));
    expect(k('deep-run-time'), findsOneWidget);
    expect(k('deep-run-progress'), findsNothing); // Never invent progress.
    driver.processed(1);
    await tester.pumpAndSettle();
    expect(find.text('Processed: 1 / 2'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    driver.finish();
    await tester.pumpAndSettle();
    expect(find.text('Completed with a verified receipt'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(receipts.single.processed, 2);
  });

  for (final language in ['ar', 'en']) {
    testWidgets('$language copies only the selected verified receipt summary', (tester) async {
      final driver = _Driver(mounted());
      final clipboard = <String>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pump(tester, driver: driver, locale: Locale(language));
      final button = k('deep-copy-verified-summary');
      expect(button, findsNothing);
      expect(k('deep-market-provenance'), findsNothing);
      await tester.tap(k('deep-run'));
      await tester.pump();
      expect(button, findsNothing);
      driver.processed(12);
      await tester.pump();
      expect(button, findsNothing);
      driver.finish(marketProvenance: PreviewDeepMarketProvenance(
          archiveSha256: 'b' * 64, marketSha256: 'c' * 64), broker: const PreviewDeepBrokerSummary(fills: 3,
          closedTrades: 1, equity: '10001.0000001', netProfit: '1.0000001',
          openProfit: '0', maxDrawdown: '0.5', equityCurve: [
            (openMs: 1743379200000, equity: 10000.0, drawdown: 0),
          ]));
      await tester.pumpAndSettle();
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final data = jsonDecode(clipboard.single) as Map;
      expect(data.keys.toSet(), {
        'schema','simulation','market','timeframe','first_open_utc',
        'end_exclusive_utc','closed_candles','receipt_sha256','broker_summary','market_provenance',
      });
      expect(data['market'], 'BINANCE:BTCUSDT');
      expect(data['closed_candles'], 365);
      expect(data['first_open_utc'], '2025-03-31T00:00:00.000Z');
      expect(data['end_exclusive_utc'], '2026-03-31T00:00:00.000Z');
      expect(data['receipt_sha256'], 'a' * 64);
      expect(data['schema'], 'tradelab.deep-backtest-summary.v2');
      expect(data['market_provenance'], {
        'archive_sha256': 'b' * 64, 'market_sha256': 'c' * 64,
      });
      expect(k('deep-market-provenance'), findsOneWidget);
      expect(data['broker_summary'], {
        'fills': 3,'closed_trades': 1,'equity':'10001.0000001',
        'net_profit':'1.0000001','open_profit':'0','max_bar_close_drawdown_amount':'0.5',
      });
      tester.state<ScrollableState>(find.byType(Scrollable).first)
          .position.jumpTo(0);
      await tester.pumpAndSettle();
      final shorter = k('deep-period-sixMonths').hitTestable();
      expect(shorter, findsOneWidget);
      await tester.tap(shorter);
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      expect(k('deep-market-provenance'), findsNothing);
      expect(clipboard, hasLength(1));
    });
  }

  test('unverified or malformed summaries cannot become clipboard content', () {
    final coverage = mounted(budget: 50);
    final window = (start: DateTime.utc(2026, 1, 1),end: DateTime.utc(2026, 3, 31));
    for (final (count, sha) in [(89, 'a' * 64), (3, 'a' * 64), (89, 'arbitrary')]) {
      expect(previewDeepSummaryJson(coverage,
          PreviewDeepReceipt(window: window, processed: count, sha256: sha)), isNull);
    }
    final day = (start: window.start, end: window.start.add(const Duration(days: 1)));
    expect(previewDeepSummaryJson(coverage,
      PreviewDeepReceipt(window: day, processed: 1, sha256: 'a' * 64,
        broker: const PreviewDeepBrokerSummary(fills: 1, closedTrades: 0,
         equity: 'not numeric', netProfit: '0', openProfit: '0', maxDrawdown: '0'))), isNull);
  });

  for (final language in ['ar', 'en']) {
    testWidgets('full count stops promising a receipt after cancellation ($language)',
        (tester) async {
      final driver = _Driver(mounted());
      final receipts = <PreviewDeepReceipt>[];
      final ar = language == 'ar';
      await pump(tester, driver: driver, locale: Locale(language),
          onVerified: receipts.add);
      await tester.tap(k('deep-run'));
      await tester.pumpAndSettle();
      driver.processed(driver.coverage.barsIn(driver.request)!);
      await tester.pumpAndSettle();
      final awaiting = find.text(ar ? 'بانتظار النتيجة النهائية'
          : 'Awaiting the final receipt');
      expect(awaiting, findsOneWidget);
      await tester.ensureVisible(k('deep-cancel'));
      await tester.tap(k('deep-cancel'));
      await tester.pumpAndSettle();
      expect(driver.cancellation.requested, isTrue);
      expect(awaiting, findsNothing);
      expect(find.text(ar ? 'ثُبّت العداد بعد طلب الإلغاء'
          : 'Count frozen after cancellation request'), findsOneWidget);
      driver.processed(driver.coverage.barsIn(driver.request)! + 1);
      driver.finish();
      await tester.pumpAndSettle();
      expect(awaiting, findsNothing);
      expect(find.text(ar ? 'آخر عداد مؤكد؛ لم يُنشر تقرير'
          : 'Last verified count; no report published'), findsOneWidget);
      expect(receipts, isEmpty);
      if (Platform.environment.containsKey('TRADELAB_DEEP_STOPPED_${language.toUpperCase()}')) {
        await tester.ensureVisible(k('deep-run-progress'));
        await tester.pumpAndSettle();
        await captureEvidence(tester,
            variable: 'TRADELAB_DEEP_STOPPED_${language.toUpperCase()}');
      }
    });
  }

  testWidgets('cancellation waits and drops late terminal reports',
      (tester) async {
    final driver = _Driver(mounted());
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    driver.processed(3);
    await tester.tap(k('deep-cancel'));
    await tester.pumpAndSettle();
    expect(driver.cancellation.requested, true);
    expect(find.textContaining('waiting for engine'), findsOneWidget);
    expect(receipts, isEmpty);
    driver.processed(driver.coverage.barsIn(driver.request)! + 1);
    driver.finish();
    await tester.pumpAndSettle();
    expect(find.text('Canceled; no report published'), findsOneWidget);
    expect(receipts, isEmpty);
  });

  for (final lang in ['ar', 'en']) {
    testWidgets('back is an explicit choice for an active run ($lang)',
        (tester) async {
      final driver = _Driver(mounted());
      final receipts = <PreviewDeepReceipt>[];
      await pump(tester,
          driver: driver, locale: Locale(lang), onVerified: receipts.add);
      await tester.tap(k('deep-run'));
      await tester.pumpAndSettle();
      driver.processed(9);
      await tester.tap(k('deep-back'));
      await tester.pumpAndSettle();
      expect(k('deep-back-keep-running'), findsOneWidget);
      expect(driver.cancellation.requested, isFalse);
      await tester.tap(k('deep-back-keep-running'));
      await tester.pumpAndSettle();
      expect(driver.cancellation.requested, isFalse);
      expect(driver.starts, 1);
      expect(k('deep-cancel'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(k('deep-back-confirm-cancel'), findsOneWidget);
      expect(driver.cancellation.requested, isFalse);
      await tester.tap(k('deep-back-confirm-cancel'));
      await tester.pumpAndSettle();
      expect(driver.cancellation.requested, isTrue);
      driver.finish();
      await tester.pumpAndSettle();
      expect(receipts, isEmpty);
      expect(find.text(lang == 'ar' ? 'أُلغي التشغيل، ولم يُنشر تقرير' :
        'Canceled; no report published'), findsOneWidget);
    });
  }

  testWidgets('an old Back prompt cannot cancel an already verified report',
      (tester) async {
    final driver = _Driver(mounted());
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    await tester.tap(k('deep-back'));
    await tester.pumpAndSettle();
    expect(k('deep-back-confirm-cancel'), findsOneWidget);
    driver.finish();
    await tester.pumpAndSettle();
    expect(receipts, hasLength(1));
    await tester.tap(k('deep-back-confirm-cancel'));
    await tester.pumpAndSettle();
    expect(driver.cancellation.requested, isFalse);
    expect(receipts, hasLength(1));
    expect(find.text('Completed with a verified receipt'), findsOneWidget);
  });

  testWidgets('cancellation wins over a late transport error', (tester) async {
    final driver = _Driver(mounted());
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    await tester.tap(k('deep-cancel'));
    await tester.pumpAndSettle();
    driver.result.completeError(StateError('worker disconnected'));
    await tester.pumpAndSettle();
    expect(find.text('Canceled; no report published'), findsOneWidget);
    expect(receipts, isEmpty);
  });

  testWidgets('a replaced archive cancels before another worker can start',
      (tester) async {
    final first = _Driver(mounted());
    final second = _Driver(mounted());
    final visible = ValueNotifier<PreviewDeepDriver>(first);
    final receipts = <PreviewDeepReceipt>[];
    addTearDown(visible.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder(
        valueListenable: visible,
        builder: (context, driver, _) => PreviewDeepBacktest(
          driver: driver,
          onVerified: receipts.add,
        ),
      ),
    ));
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    visible.value = second;
    await tester.pumpAndSettle();
    expect(first.cancellation.requested, isTrue);
    expect(k('deep-run'), findsNothing);
    expect(second.starts, 0);
    first.finish();
    await tester.pumpAndSettle();
    expect(receipts, isEmpty);
    await tester.tap(k('deep-run'));
    await tester.pumpAndSettle();
    expect(second.starts, 1);
    second.finish();
    await tester.pumpAndSettle();
    expect(receipts, hasLength(1));
  });

  testWidgets('runtime budget failure is not a partial report', (tester) async {
    final driver = _Driver(mounted());
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    await tester.tap(k('deep-run'));
    driver.processed(7);
    driver.result
        .completeError(const PreviewDeepFailure(PreviewDeepFailureKind.budget));
    await tester.pumpAndSettle();
    expect(find.textContaining('Resource budget exceeded'), findsOneWidget);
    expect(find.text('Processed: 7 / 365'), findsOneWidget);
    expect(receipts, isEmpty);
  });

  testWidgets('incomplete terminal count and corrupt progress fail closed',
      (tester) async {
    final driver = _Driver(mounted());
    final receipts = <PreviewDeepReceipt>[];
    await pump(tester, driver: driver, onVerified: receipts.add);
    await tester.tap(k('deep-run'));
    driver.processed(366);
    expect(driver.cancellation.requested, true);
    driver.finish(bars: 364);
    await tester.pumpAndSettle();
    expect(find.text('Run failed; no report published'), findsOneWidget);
    expect(receipts, isEmpty);
  });
}
