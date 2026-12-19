/// Test-only actual worker receipt handoff: generate the witness with
/// `python -m history_engine.monthly_risk_witness`, using synthetic candles.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_quant_native_report_store.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_deep_backtest_driver.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_deep_backtest.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

class _ReceiptPort implements PreviewDeepHistoryWorker {
  _ReceiptPort(this.wire);
  final Map<String, Object?> wire;

  @override
  Future<Map<String, Object?>> deepBacktestCoverage(
          Map<String, Object?> scope) async =>
      (wire['coverage'] as Map<String, Object?>);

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

void main() {
  final fixture =
      Platform.environment['TRADELAB_ACTUAL_MONTHLY_WORKER_RECEIPT'];
  final picture = Platform.environment['TRADELAB_ACTUAL_MONTHLY_WORKER_IMAGE'];
  final font = Platform.environment['TRADELAB_ACTUAL_MONTHLY_WORKER_FONT'];
  if (fixture != null && font != null) {
    setUpAll(() async {
      final loader = FontLoader('DeepMonthWitness')
        ..addFont(
            Future.value(ByteData.sublistView(File(font).readAsBytesSync())));
      await loader.load();
    });
  }

  testWidgets(
      'real closed-history worker receipt enters the Deep Backtest chart and risk inspector',
      (tester) async {
    final wire =
        jsonDecode(File(fixture!).readAsStringSync()) as Map<String, Object?>;
    final script = PineWorkspaceScript(
      id: 'closed-risk-witness',
      title: 'Synthetic-candle worker witness',
      kind: PineLaneKind.strategy,
      source: wire['source'] as String,
    );
    FlutterSecureStorage.setMockInitialValues({});
    final store = QuantNativeReportStore();
    const day = Duration.millisecondsPerDay;
    PreviewDeepReceipt? live;
    final driver = await Preview34DeepBacktestDriver.discover(
      spotSymbol: 'BTCUSDT',
      timeframeMs: Duration.millisecondsPerDay,
      script: script,
      worker: () async => _ReceiptPort(wire),
      cancellation: PreviewDeepCancellation(),
      current: () => true,
    );
    expect(driver, isNotNull);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 840);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const canvas = Key('actual-monthly-worker-capture');
    await tester.pumpWidget(RepaintBoundary(
      key: canvas,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: preview34Theme(Brightness.light,
            fontFamily: font == null ? null : 'DeepMonthWitness'),
        home: PreviewDeepBacktest(driver: driver, strategyTitle: script.title,
          onVerified: (receipt) => live = receipt),
      ),
    ));
    await tester.pumpAndSettle();
    final all = find.byKey(const Key('deep-period-all'));
    await tester.scrollUntilVisible(all, 140);
    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deep-run')));
    await tester.pumpAndSettle();
    expect(find.text('Processed: 61 / 61'), findsOneWidget);
    expect(find.text('Completed with a verified receipt'), findsOneWidget);
    final locate = find.text('110.00');
    await tester.scrollUntilVisible(locate, 140);
    expect(locate, findsOneWidget);
    final row = find.byKey(const Key('deep-monthly-risk'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('2026-01-01 — 2026-03-01 UTC'), findsOneWidget);
    expect(find.text('-0.0167'), findsOneWidget);
    expect(find.text('-0.0232'), findsOneWidget);
    expect(tester.takeException(), isNull);

    expect(live!.broker!.monthlyRisk?.count, 2);
    final restored = await tester.runAsync(() async {
      await store.save(symbol: 'BTCUSDT', timeframeMs: day,
        script: script, receipt: live!);
      return store.read(symbol: 'BTCUSDT', timeframeMs: day, script: script);
    });
    expect(restored!.broker!.monthlyRisk, live!.broker!.monthlyRisk);
    expect(restored.broker!.recentClosed, isEmpty);

    if (picture != null) {
      final render =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(canvas));
      final png = await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: 1);
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      });
      File(picture).writeAsBytesSync(
          png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
    }
  }, skip: fixture == null);
}
