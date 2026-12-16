import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_backtest_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const _capture = Key('deep-span-capture');
const _day = Duration.millisecondsPerDay;
Finder key(String k) => find.byKey(Key(k));

class _WorkerReceipt implements PreviewDeepHistoryWorker {
  _WorkerReceipt(this.wire);
  final Map<String, Object?> wire;

  @override
  Future<Map<String, Object?>> deepBacktestCoverage(
          Map<String, Object?> scope) async =>
      wire['coverage'] as Map<String, Object?>;

  @override
  Future<Map<String, Object?>> deepBacktestRun(
    Map<String, Object?> scope, {
    required String source,
    required Map<String, Object?> inputs,
  }) async {
    expect(source, wire['source']);
    expect(inputs, isEmpty);
    return wire['result'] as Map<String, Object?>;
  }

  @override
  Future<void> dispose() async {}
}

class _Fixture implements PreviewDeepDriver {
  @override
  final coverage = PreviewDeepCoverage(
      symbol: 'BINANCE:BTCUSDT',
      timeframe: '1D',
      firstUtc: DateTime.utc(2026, 1, 1),
      endUtc: DateTime.utc(2026, 3, 1),
      interval: const Duration(days: 1),
      candles: 59,
      maxRunBars: 59);

  @override
  Future<PreviewDeepReceipt> run(
    PreviewDeepWindow window, {
    required PreviewDeepCancellation cancellation,
    required ValueChanged<int> onProcessed,
  }) async {
    final total = coverage.barsIn(window)!;
    onProcessed(total);
    final start = window.start.millisecondsSinceEpoch;
    return PreviewDeepReceipt(
      window: window,
      processed: total,
      sha256: 'a' * 64,
      broker: PreviewDeepBrokerSummary(
        fills: 2,
        closedTrades: 0,
        equity: '100',
        netProfit: '0',
        openProfit: '0',
        maxDrawdown: '100',
        equityCurve: [
          (openMs: start, equity: 100, drawdown: 0),
          (openMs: start + 7 * _day, equity: 200, drawdown: 0),
          (
            openMs: window.end.millisecondsSinceEpoch - _day,
            equity: 100,
            drawdown: 100
          ),
        ],
      ),
    );
  }
}

void main() {
  final path = Platform.environment['TRADELAB_ACTUAL_MONTHLY_WORKER_RECEIPT'];
  final folder = Platform.environment['TRADELAB_DEEP_SPAN_RENDER'];
  if (folder != null) {
    setUpAll(() async {
      for (final (name, file) in [
        ('SpanArabic', 'NotoSansArabic-Regular.ttf'),
        ('SpanLatin', 'NotoSans-Regular.ttf'),
      ]) {
        final raw =
            File('/usr/share/fonts/truetype/noto/$file').readAsBytesSync();
        await (FontLoader(name)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    });
  }

  test('the range uses witnessed UTC samples without imputing gaps or drawdown',
      () {
    const values = <PreviewDeepEquityPoint>[
      (openMs: 1000, equity: 100, drawdown: 0),
      (openMs: 90000, equity: 200, drawdown: 0),
      (openMs: 300000, equity: 125, drawdown: 75),
    ];
    final measured = previewDeepMeasureSamples(values, 2, 1)!;
    expect(measured, (
      firstMs: 90000,
      lastMs: 300000,
      observedSamples: 2,
      equityChange: -75.0,
      drawdownChange: 75.0
    ));
    expect(previewDeepMeasureSamples(values, 1, 1), isNull);
    expect(previewDeepMeasureSamples(values, -1, 1), isNull);
    expect(previewDeepMeasureSamples([values[0], values[0]], 0, 1), isNull);
    expect(
        previewDeepMeasureSamples([
          values.first,
          (openMs: 90000, equity: 4, drawdown: null),
        ], 0, 1)!
            .drawdownChange,
        isNull);
    expect(
        previewDeepMeasureSamples([
          values.first,
          (openMs: 90000, equity: double.infinity, drawdown: 0),
        ], 0, 1),
        isNull);
  });

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale actual measurement workflow at 240dp and 1.25 text scale',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(240, 780);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      var driver = _Fixture() as PreviewDeepDriver;
      List<Map<String, Object?>>? witnessed;
      if (path != null) {
        final wire =
            jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
        final result = wire['result'] as Map;
        witnessed = (result['receipt']['equity_curve'] as List)
            .cast<Map<String, Object?>>();
        final script = PineWorkspaceScript(
            id: 'measured-witness',
            title: 'Synthetic worker witness',
            kind: PineLaneKind.strategy,
            source: wire['source'] as String);
        driver = (await Preview34DeepBacktestDriver.discover(
          spotSymbol: 'BTCUSDT',
          timeframeMs: _day,
          script: script,
          worker: () async => _WorkerReceipt(wire),
          cancellation: PreviewDeepCancellation(),
          current: () => true,
        ))!;
      }

      Widget app(PreviewDeepDriver input) => RepaintBoundary(
          key: _capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(locale),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: preview34Theme(
                locale == 'ar' ? Brightness.dark : Brightness.light,
                fontFamily: folder == null
                    ? null
                    : locale == 'ar'
                        ? 'SpanArabic'
                        : 'SpanLatin',
                fontFamilyFallback:
                    folder == null ? null : const ['SpanLatin', 'SpanArabic']),
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.25)),
                child: child!),
            home: PreviewDeepBacktest(driver: input),
          ));

      Future<void> expose(String name, {double delta = 120}) async {
        final target = key(name);
        if (target.hitTestable().evaluate().isEmpty) {
          await t.scrollUntilVisible(target, delta);
          await t.pumpAndSettle();
        }
        expect(target.hitTestable(), findsOneWidget, reason: name);
      }

      Future<void> tap(String name, {double delta = 120}) async {
        await expose(name, delta: delta);
        await t.tap(key(name));
        await t.pumpAndSettle();
      }

      Future<void> plotAt(String plot, double fraction,
          {double delta = -130}) async {
        await expose(plot, delta: delta);
        final r = t.getRect(key(plot));
        await t
            .tapAt(Offset(r.left + 6 + (r.width - 12) * fraction, r.center.dy));
        await t.pumpAndSettle();
      }

      String text(String name) => t.widget<Text>(key(name)).data!;

      await t.pumpWidget(app(driver));
      await t.pumpAndSettle();
      await tap('deep-period-all');
      expect(key('deep-curve-measure'), findsNothing);
      await tap('deep-run');
      await t.scrollUntilVisible(key('deep-run-status'), 120);
      await t.pumpAndSettle();
      expect(
          find.text(locale == 'ar'
              ? 'اكتمل بقرينة متحققة'
              : 'Completed with a verified receipt'),
          findsOneWidget);
      final observed = witnessed == null
          ? DateTime.utc(2026, 1, 8) : DateTime.utc(2026, 1, 31);
      final observedKey = key(
          'deep-curve-lookup-point-${observed.millisecondsSinceEpoch}');
      await tap('deep-curve-sample-lookup');
      await t.enterText(key('deep-curve-lookup-query'), '2026-02-31');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(text('deep-curve-lookup-count'), locale == 'ar'
          ? 'لا توجد عينة بهذا الوقت.' : 'No observed sample at this time.');
      expect(observedKey, findsNothing);
      await t.enterText(key('deep-curve-lookup-query'),
          observed.toIso8601String());
      await t.pumpAndSettle();
      await t.ensureVisible(observedKey);
      expect(observedKey.hitTestable(), findsOneWidget);
      expect(t.getSize(observedKey).height, greaterThanOrEqualTo(44));
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await expose('deep-equity-sample', delta: -120);
      expect(text('deep-equity-sample'), contains(observed.toIso8601String()));
      await tap('deep-curve-measure');
      expect(key('deep-curve-measure-pending'), findsOneWidget);
      await plotAt('deep-equity-curve', 1);
      await expose('deep-curve-measured-equity');
      expect(text('deep-curve-measured-equity'), '-100');
      expect(text('deep-curve-measured-count'), witnessed == null ? '2' : '30');
      expect(text('deep-curve-measured-loss'), '+100');
      if (witnessed != null) {
        expect(text('deep-curve-measured-utc'),
            '2026-01-31 00:00:00 UTC\n2026-03-01 00:00:00 UTC');
      }
      await tap('deep-curve-select-drawdown', delta: -150);
      expect(key('deep-drawdown-curve'), findsOneWidget);
      await expose('deep-curve-measured-equity');
      expect(text('deep-curve-measured-equity'), '-100');

      if (folder != null) {
        t.view.physicalSize = const Size(320, 920);
        await t.pumpAndSettle();
        final heading = key('deep-curve-select-equity');
        final scrollable = Scrollable.of(t.element(heading));
        await scrollable.position
            .ensureVisible(t.renderObject(heading), alignment: 0);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final boundary =
              t.renderObject<RenderRepaintBoundary>(find.byKey(_capture));
          final image = await boundary.toImage();
          try {
            final png =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/TradeLab-Deep-Curve-Span-$locale-Linux.png')
                .writeAsBytesSync(png.buffer
                    .asUint8List(png.offsetInBytes, png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await tap('deep-curve-previous', delta: -120);
      if (witnessed == null) {
        expect(key('deep-curve-measure-pending'), findsOneWidget);
      } else {
        await expose('deep-curve-measured-equity');
        expect(text('deep-curve-measured-equity'), '-110');
      }
      await tap('deep-curve-next', delta: -105);
      await tap('deep-curve-measure');
      expect(key('deep-curve-measured-span'), findsNothing);
      await tap('deep-curve-measure');
      expect(key('deep-curve-measure-pending'), findsOneWidget);
      await tap('deep-curve-sample-lookup', delta: -110);
      await t.enterText(key('deep-curve-lookup-query'), observed.toIso8601String());
      await t.pumpAndSettle();
      await t.pumpWidget(app(_Fixture()));
      await t.pumpAndSettle();
      if (observedKey.evaluate().isNotEmpty) {
        await t.ensureVisible(observedKey);
        await t.tap(observedKey);
        await t.pumpAndSettle();
        expect(key('deep-curve-lookup-retired'), findsOneWidget);
      }
      if (key('deep-curve-lookup-retired').evaluate().isNotEmpty ||
          key('deep-curve-lookup-query').evaluate().isNotEmpty) {
        expect(key('deep-curve-lookup-retired'), findsOneWidget);
        expect(key('deep-curve-lookup-query'), findsNothing);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      expect(key('deep-curve-measure-pending'), findsNothing);
      expect(key('deep-curve-measured-span'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
