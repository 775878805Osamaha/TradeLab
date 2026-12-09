import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/main.dart';
import 'package:tradelab_flutter/replay/replay_checkpoint.dart';
import 'package:tradelab_flutter/replay/replay_frame_boundary.dart';
import 'package:tradelab_flutter/replay/replay_playback_speed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final scenario in ['latest', 'empty latest', 'seek during request', 'round trip',
    'round trip after rewind', 'unavailable target', 'mobile zoom', 'cancel request']) {
  testWidgets('intraday timeframe switch preserves the visible Replay time ($scenario)',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final base = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    final latestPageEmpty = scenario == 'empty latest';
    final cancel = scenario == 'cancel request';
    final delayed = scenario == 'seek during request' || cancel;
    final rewind = scenario == 'round trip after rewind';
    final roundTrip = scenario == 'round trip' || rewind;
    final unavailable = scenario == 'unavailable target';
    final zoom = scenario == 'mobile zoom';
    final releaseFirstFrame = Completer<void>();
    var newFrameRequests = 0;
    var boundedRequests = 0;
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') return http.Response('[]', 200);
      final minutes = request.url.queryParameters['interval'] == '5m' ? 5 : 1;
      final step = minutes * 60000;
      if (minutes == 5 && unavailable) return http.Response('[]', 200);
      if (minutes == 5 && ++newFrameRequests == 1 && delayed) {
        await releaseFirstFrame.future;
      }
      if (minutes == 5 && latestPageEmpty) {
        final endTime = request.url.queryParameters['endTime'];
        if (endTime == null) return http.Response('[]', 200);
        boundedRequests++;
        expect(int.parse(endTime), base + 15 * 60000 + 96 * step - 1);
      }
      return http.Response(jsonEncode([
        for (var i=0; i < 30 ~/ minutes; i++)
          [base + i*step, '${100 + i*minutes}', '${105 + i*minutes}',
            '${99 + i*minutes}', '${103 + i*minutes}', '1',
            base + (i+1)*step - 1],
      ]), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(Size(zoom ? 320 : 390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    dynamic painter() {
      final chart = find.byKey(const Key('chart-gesture-area'));
      return tester.widget<CustomPaint>(
        find.descendant(of: chart, matching: find.byType(CustomPaint)).first).painter;
    }
    List<TradeCandle> candles() => painter().candles as List<TradeCandle>;
    ChartViewport viewport() => painter().viewport as ChartViewport;
    final before = candles().length;
    expect(before, 15);
    double? zoomedWidth;
    if (zoom) {
      await tester.drag(find.byKey(const Key('chart-time-axis-gesture')), const Offset(62, 0));
      await tester.pumpAndSettle();
      zoomedWidth = viewport().barWidth;
      expect(zoomedWidth, greaterThan(ChartViewport.defaultBarWidth));
    }
    if (roundTrip) {
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('تقدم شمعة'));
        await tester.pumpAndSettle();
      }
      expect(candles(), hasLength(17));
    }
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-timeframe-5m')));
    await tester.pumpAndSettle();
    if (unavailable) {
      expect(candles(), hasLength(15));
      expect(candles().last.close, 117);
      expect(find.textContaining('بقي الإطار الحالي'), findsOneWidget);
      await tester.tap(find.byTooltip('إغلاق Replay'));
      await tester.pumpAndSettle();
      return;
    }
    if (delayed) {
      expect(newFrameRequests, 1);
      final waiting = find.byKey(const Key('replay-timeframe-pending'));
      expect(waiting, findsOneWidget);
      expect(candles(), hasLength(15));
      if (cancel) {
        await tester.tap(find.byKey(const Key('timeframe-picker')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('favorite-timeframe-1m')));
        await tester.pumpAndSettle();
      } else {
        await tester.tap(find.byTooltip('تقدم شمعة'));
        await tester.pumpAndSettle();
        expect(candles(), hasLength(16));
        await tester.tap(find.byTooltip('رجوع شمعة'));
        await tester.pumpAndSettle();
      }
      expect(waiting, findsNothing);
      expect(candles(), hasLength(15));
      releaseFirstFrame.complete();
      await tester.pumpAndSettle();
      expect(candles(), hasLength(15));
      await tester.tap(find.byKey(const Key('timeframe-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('favorite-timeframe-5m')));
      await tester.pumpAndSettle();
      expect(newFrameRequests, 2);
    }
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    expect(boundedRequests, latestPageEmpty ? 1 : 0);
    expect(candles(), hasLength(3));
    expect(candles().last.close, 113);
    if (zoomedWidth != null) expect(viewport().barWidth, zoomedWidth);
    expect(candles().any((bar) => bar.open >= 115), isFalse);
    if (roundTrip) {
      if (rewind) {
        await tester.tap(find.byTooltip('رجوع شمعة'));
        await tester.pumpAndSettle();
        expect(candles(), hasLength(2));
      }
      await tester.tap(find.byKey(const Key('timeframe-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('favorite-timeframe-1m')));
      await tester.pumpAndSettle();
      expect(candles(), hasLength(rewind ? 10 : 17));
      expect(candles().last.close, rewind ? 112 : 119);
      await tester.tap(find.byTooltip('إغلاق Replay'));
      await tester.pumpAndSettle();
      return;
    }
    await tester.tap(find.byTooltip('تقدم شمعة'));
    await tester.pumpAndSettle();
    expect(candles(), hasLength(4));
    expect(candles().last.close,118);
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
  });

  }

  test('Replay timeframe switch exposes only closes at or before the cursor', () {
    final candle = TradeCandle(11, 14, 9, 12);
    final rows = [for (final t in [600000, 900000, 1200000, 1500000])
      MarketBar(t, candle)];
    expect(ReplayFrameBoundary.confirmedThrough(MarketBar(1140000, candle), '1m'),
      1200000);
    expect(ReplayFrameBoundary.cutoff(rows, '5m', 1200000), 2);
    expect(ReplayFrameBoundary.cutoff(rows, '5m', 1199999), 1);
    expect(ReplayFrameBoundary.cutoff(rows, '5m', 600000), isNull);
    expect(ReplayFrameBoundary.cutoff(rows, '5m', 2000000), isNull);
    expect(ReplayFrameBoundary.cutoff([rows[0], rows[3]], '5m', 1250000), isNull);
    expect(ReplayFrameBoundary.cutoff(rows, '1D', 1200000), isNull);
  });

  test('Binance calendar switches honor leap months, weeks and source', () {
    final candle = TradeCandle(11, 14, 9, 12);
    int t(int month, [int day = 1]) =>
        DateTime.utc(2024, month, day).millisecondsSinceEpoch;
    MarketBar bar(int month, [int day = 1]) =>
        MarketBar(t(month, day), candle);
    final months = [bar(1), bar(2), bar(3), bar(4)];
    expect(ReplayFrameBoundary.confirmedThrough(bar(2), '1M', binance: true),
        t(3));
    expect(ReplayFrameBoundary.cutoff(months, '1M', t(3) - 1, binance: true), 1);
    expect(ReplayFrameBoundary.cutoff(months, '1M', t(3), binance: true), 2);
    expect(ReplayFrameBoundary.cutoff(months, '1M', t(3)), isNull);
    expect(ReplayFrameBoundary.cutoff([bar(1), bar(4)], '1M', t(3),
        binance: true), isNull);
    expect(ReplayFrameBoundary.confirmedThrough(bar(2, 5), '1W', binance: true),
        t(2, 12));
    expect(ReplayFrameBoundary.confirmedThrough(bar(2, 6), '1W', binance: true),
        isNull);
  });

  testWidgets('daily to monthly Replay keeps the cursor and hides March',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    int t(int month, [int day = 1]) =>
        DateTime.utc(2024, month, day).millisecondsSinceEpoch;
    List<Object> row(int start, int end, int price) =>
        [start, '$price', '${price + 1}', '${price - 1}', '$price', '1', end - 1];
    final controller = MarketController(api: MarketApi(client: MockClient((r) async {
      if (r.url.path != '/api/v3/klines') return http.Response('[]', 200);
      return http.Response(jsonEncode(switch (r.url.queryParameters['interval']) {
        '1M' => [for (var i = 1; i <= 4; i++) row(t(i), t(i + 1), i * 100)],
        '1d' => [for (var i = 25; i < 35; i++) row(t(2, i), t(2, i + 1), i + 50)],
        _ => [],
      }), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    Future<void> frame(String key) async {
      await tester.tap(find.byKey(const Key('timeframe-picker')));
      await tester.pumpAndSettle();
      final option = find.byKey(Key('timeframe-option-$key'));
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
    }
    List<double> closes() {
      final dynamic painter = tester.widget<CustomPaint>(find.descendant(
        of: find.byKey(const Key('chart-gesture-area')),
        matching: find.byType(CustomPaint)).first).painter;
      return (painter.candles as List<TradeCandle>).map((c) => c.close).toList();
    }
    await frame('1D');
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(closes(), [75, 76, 77, 78, 79]);
    await frame('1M');
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    expect(closes(), [100, 200]);
    await frame('1D');
    expect(closes(), [75, 76, 77, 78, 79]);
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
  });

  test('Replay transfer anchors a panned view only to confirmed source time', () {
    const minute = 60000, plot = 200.0;
    final candle = TradeCandle(11, 14, 9, 12);
    final old = [for (var i = 0; i < 100; i++) MarketBar((i + 5) * minute, candle)];
    final next = [for (var i = 0; i < 22; i++) MarketBar((i + 1) * 5 * minute, candle)];
    const viewport = ChartViewport(barWidth: 10, scrollBars: 70);
    ChartViewport transfer(List<MarketBar> bars, int through) =>
      ReplayFrameBoundary.transferViewport(viewport, plotWidth: plot,
        oldBars: old, oldCount: 100, newBars: bars, newCount: through,
        targetDurationMs: 5 * minute);
    final oldIndex = viewport.indexAt(x: 100, plotWidth: plot, candleCount: 100)!;
    final newIndex = next.lastIndexWhere((bar) => bar.timestamp <= old[oldIndex].timestamp);
    final x = viewport.chartX(index: oldIndex, candleCount: 100, plotWidth: plot);
    final mapped = transfer(next, 20);
    expect(mapped.chartX(index: newIndex, candleCount: 20, plotWidth: plot), x);
    expect(mapped.scrollBars, greaterThan(0));
    expect(transfer(next, newIndex).scrollBars, 0); // Candidate is hidden.
    expect(transfer(next.skip(newIndex + 1).toList(), 20 - newIndex - 1).scrollBars, 0);
  });

  test('Replay checkpoint accepts only exact source and confirmed OHLC', () {
    const scope = 'ctrader:A:XAUUSD:5m:candles';
    final first = MarketBar(1, TradeCandle(11, 12, 10, 11));
    final target = MarketBar(2, TradeCandle(11, 13, 10, 12));
    final latest = MarketBar(3, TradeCandle(12, 14, 10, 13));
    final value = ReplayCheckpoint.capture(scope, target, ReplayPlaybackSpeed.twice);
    final restored = ReplayCheckpoint.tryRead(value.encode())!;
    expect(restored.speed, ReplayPlaybackSpeed.twice);
    expect(restored.cutoffIn(scope, [target, latest]), 1);
    expect(restored.cutoffIn(scope, [first, target, latest]), 2);
    expect(restored.cutoffIn(scope, [first, latest]), isNull);
    expect(restored.cutoffIn(scope, [first, target]), isNull);
    expect(restored.cutoffIn('ctrader:B:XAUUSD:5m:candles', [target, latest]), isNull);
    expect(restored.cutoffIn(scope, [
      MarketBar(2, TradeCandle(11, 13, 10, 11)), latest,
    ]), isNull);
    expect(ReplayCheckpoint.tryRead('{"v":2}'), isNull);
    expect(ReplayCheckpoint.tryRead('broken json'), isNull);
  });

  testWidgets('minute replay crosses verified candles and pauses without leaking unverified bars',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final base = DateTime.utc(2026,1,1).millisecondsSinceEpoch;
    const frame = 300000, minute = 60000;
    final target = base + 3 * frame;
    List<Object> row(int ts, int span, List<int> prices) => [
      ts, ...prices.map((p) => '$p'), '1', ts + span - 1,
    ];
    var windows = 0;
    final nextWindowReady = Completer<void>();
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      final url = request.url;
      if (url.path != '/api/v3/klines') return http.Response('[]', 200);
      expect(url.host, 'api.binance.com');
      if (url.queryParameters['endTime'] != null) {
        expect(url.queryParameters['interval'], '1m');
        expect(url.queryParameters['limit'], '5');
        final start = int.parse(url.queryParameters['endTime']!) + 1 - frame;
        windows++;
        if (start == target + 2 * frame) {
          return http.Response('[]', 200);
        }
        expect(start, anyOf(target, target+frame));
        if (start == target + frame) await nextWindowReady.future;
        final parts = start == target ? [
          [103,105,102,104],[104,107,101,106],[106,108,100,107],
          [107,109,105,108],[108,110,106,109],
        ] : [
          [104,105,103,104],[104,106,102,105],[105,107,103,106],
          [106,108,104,107],[107,108,104,105],
        ];
        return http.Response(jsonEncode([
          for (var i=0;i<parts.length;i++) row(start+i*minute, minute, parts[i]),
        ]),200);
      }
      final span = url.queryParameters['interval']=='5m' ? frame : minute;
      return http.Response(jsonEncode([
        for (var i=0;i<6;i++) row(base+i*span, span,
          i==3 ? [103,110,100,109] : [100+i,104+i,98+i,101+i]),
      ]),200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller:controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-timeframe-5m')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    final chart = find.byKey(const Key('chart-gesture-area'));
    dynamic painter() => tester.widget<CustomPaint>(find.descendant(of: chart,
      matching: find.byType(CustomPaint)).first).painter;
    List<TradeCandle> candles() => painter().candles as List<TradeCandle>;
    ChartViewport viewport() => painter().viewport as ChartViewport;
    double firstCandleX() => viewport().chartX(index: 0,
      candleCount: candles().length, plotWidth: tester.getSize(chart).width - 61);
    final more = find.byKey(const Key('replay-options'));
    final intervalPicker = find.byKey(const Key('replay-update-interval'));
    Future<void> chooseInterval(String interval) async {
      await tester.tap(intervalPicker);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('replay-interval-$interval')));
      await tester.pumpAndSettle();
    }
    expect(candles().length,3);
    expect(windows,0);
    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }
    await tester.tap(more);
    await tester.pumpAndSettle();
    await shortcut(LogicalKeyboardKey.arrowRight);
    expect(candles().length,3, reason:'A modal must not advance Replay');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await chooseInterval('1m');
    final minuteStep = find.byTooltip('تقدم دقيقة');
    final minuteButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'تقدم دقيقة',
    );
    expect(minuteStep,findsOneWidget);
    expect(windows,1);
    expect(candles().length,3, reason:'Loading details never reveals them');
    await tester.timedDragFrom(tester.getCenter(chart), const Offset(-65, 0),
      const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(viewport().scrollBars, lessThan(0));
    final inspectedX = firstCandleX();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(candles().length,4);
    expect(candles().last.high,105);
    expect(candles().last.low,102);
    expect(candles().last.close,104);
    expect(find.textContaining('قيد التكوين · O'), findsOneWidget);
    expect(firstCandleX(), closeTo(inspectedX, 1e-8),
      reason: 'A partial candle must not snap the historical viewport');
    await tester.tap(more);
    await tester.pumpAndSettle();
    final practice = tester.widget<ListTile>(find.byKey(const Key('replay-practice-order')));
    expect(practice.enabled,isFalse);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await chooseInterval('auto');
    expect(candles().length,3, reason:'Cancel removes only the unfinished preview');
    expect(firstCandleX(), closeTo(inspectedX, 1e-8));
    expect(find.byTooltip('تقدم شمعة'),findsOneWidget);
    await chooseInterval('1m');
    final play = find.byKey(const Key('replay-play-pause'));
    const tick = Duration(milliseconds: 650);
    await shortcut(LogicalKeyboardKey.arrowDown);
    expect(tester.widget<IconButton>(play).tooltip,'إيقاف');
    await shortcut(LogicalKeyboardKey.arrowDown);
    expect(tester.widget<IconButton>(play).tooltip,'تشغيل');
    await shortcut(LogicalKeyboardKey.arrowDown);
    for (var i=1;i<=4;i++) {
      await tester.pump(tick);
      expect(candles().last.high, lessThan(110));
    }
    await tester.pump(tick);
    expect(candles().length,4);
    expect(candles().last.high,110);
    expect(candles().last.close,109);
    expect(find.textContaining('قيد التكوين · O'), findsNothing);
    expect(firstCandleX(), closeTo(inspectedX, 1e-8),
      reason: 'Replacing a preview with the verified candle must not shift history');
    expect(windows,3);
    expect(tester.widget<IconButton>(play).tooltip,'إيقاف');
    expect(tester.widget<IconButton>(minuteButton).onPressed,isNull);

    await shortcut(LogicalKeyboardKey.arrowRight);
    await tester.pump(tick);
    expect(candles().length,4, reason:'Waiting must not reveal the next full bar');
    nextWindowReady.complete();
    await tester.pump();
    await tester.pump(tick);
    expect(candles().length,5);
    expect(candles().last.high,105);
    expect(candles().last.low,103);
    await tester.pump(tick * 4);
    await tester.pump();
    expect(windows,4);
    expect(candles().length,5);
    expect(candles().last.close,105);
    expect(find.textContaining('توقف Replay عند آخر شمعة مكتملة'),findsOneWidget);
    expect(tester.widget<IconButton>(play).onPressed,isNull);
    expect(tester.widget<IconButton>(minuteButton).onPressed,isNull);
    expect(find.byTooltip('تقدم شمعة'),findsNothing);

    await chooseInterval('auto');
    expect(find.byTooltip('تقدم شمعة'),findsOneWidget);
    expect(candles().length,5, reason:'Leaving fine mode does not advance replay');
    final lastClosed = candles().last;
    ScaffoldMessenger.of(tester.element(chart)).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    final recenter = find.byKey(const Key('replay-recenter-current'));
    await tester.ensureVisible(recenter);
    await tester.tap(recenter);
    await tester.pumpAndSettle();
    expect(viewport().scrollBars, 0);
    expect(candles().length, 5, reason: 'Recenter does not seek or exit Replay');
    expect(candles().last, same(lastClosed));
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('replay-continue-last')));
    await tester.pumpAndSettle();
    expect(candles().length,5, reason:'Restore the verified cutoff, not a midpoint');
    expect(candles().last.close,lastClosed.close);
    expect(tester.widget<IconButton>(play).tooltip,'تشغيل');
    expect(find.byTooltip('تقدم شمعة'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('update picker separates finer Binance intervals from chart frame and speed',
      (tester) async {
    final base = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    const minute = 60000, chartFrame = 15 * minute, dayFrame = 1440 * minute;
    final target = base + 3 * chartFrame;
    final monthTarget = DateTime.utc(2026, 4).millisecondsSinceEpoch;
    final nextMonth = DateTime.utc(2026, 5).millisecondsSinceEpoch;
    final delayedMinute = Completer<void>();
    final fineRequests = <String>[];
    List<Object> row(int ts, int span, List<int> prices) =>
      [ts, ...prices.map((p) => '$p'), '1', ts + span - 1];
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      final uri = request.url;
      if (uri.path != '/api/v3/klines') return http.Response('[]', 200);
      final interval = uri.queryParameters['interval']!;
      if (uri.queryParameters['endTime'] != null) {
        fineRequests.add(interval);
        if (interval == '1m') {
          await delayedMinute.future;
          return http.Response('[]', 200);
        }
        if (interval == '1d') {
          final requestedEnd = int.parse(uri.queryParameters['endTime']!);
          final isApril = requestedEnd == nextMonth - 1;
          final start = isApril ? monthTarget : nextMonth;
          final dayCount = isApril ? 30 : 31;
          expect(requestedEnd, start + dayCount * dayFrame - 1);
          expect(uri.queryParameters['limit'], '$dayCount');
          return http.Response(jsonEncode([
            for (var i = 0; i < dayCount; i++) row(start + i * dayFrame, dayFrame,
              i == dayCount - 1 ? [104, 110, 100, 109] : [103, 105, 101, 104]),
          ]), 200);
        }
        if (interval == '4h') {
          const span = 240 * minute;
          final dayTarget = base + 3 * dayFrame;
          expect(uri.queryParameters['limit'], '6');
          expect(uri.queryParameters['endTime'], '${dayTarget + dayFrame - 1}');
          return http.Response(jsonEncode([
            for (var i = 0; i < 6; i++) row(dayTarget + i*span, span,
              i == 5 ? [104, 110, 100, 109] : [103, 105, 101, 104]),
          ]), 200);
        }
        expect(interval, '5m');
        expect(uri.queryParameters['limit'], '3');
        expect(uri.queryParameters['endTime'], '${target + chartFrame - 1}');
        return http.Response(jsonEncode([
          row(target, 5 * minute, [103, 105, 101, 104]),
          row(target + 5 * minute, 5 * minute, [104, 108, 102, 106]),
          row(target + 10 * minute, 5 * minute, [106, 110, 100, 109]),
        ]), 200);
      }
      if (interval == '1M') {
        int month(int i) => DateTime.utc(2026, i + 1).millisecondsSinceEpoch;
        return http.Response(jsonEncode([
          for (var i = 0; i < 6; i++) row(month(i), month(i + 1) - month(i),
            i >= 3 ? [103, 110, 100, 109] : [100 + i, 104 + i, 98 + i, 101 + i]),
        ]), 200);
      }
      final duration = switch (interval) {
        '15m' => chartFrame, '1d' => dayFrame, _ => minute,
      };
      return http.Response(jsonEncode([
        for (var i = 0; i < 6; i++)
          row(base + ((interval == '15m' && i > 3) ? i + 1 : i) * duration, duration,
          i == 3 ? [103, 110, 100, 109] : [100 + i, 104 + i, 98 + i, 101 + i]),
      ]), 200);
    })));
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-timeframe-15m')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    final intervalPicker = find.byKey(const Key('replay-update-interval'));
    final strip = find.byKey(const Key('replay-compact-bar'));
    expect(tester.getSize(strip).height, 49);
    expect(tester.getSize(intervalPicker).width, greaterThanOrEqualTo(44));
    final chart = find.byKey(const Key('chart-gesture-area'));
    List<TradeCandle> candles() {
      final dynamic painter = tester.widget<CustomPaint>(find.descendant(
        of: chart, matching: find.byType(CustomPaint)).first).painter;
      return painter.candles as List<TradeCandle>;
    }
    Future<void> showIntervals() async {
      await tester.tap(intervalPicker);
      await tester.pumpAndSettle();
    }
    await showIntervals();
    for (final option in ['auto', '1m', '3m', '5m']) {
      expect(find.byKey(Key('replay-interval-$option')), findsOneWidget);
    }
    expect(find.byKey(const Key('replay-interval-15m')), findsNothing);
    expect(find.byKey(const Key('replay-interval-30m')), findsNothing);
    await tester.tap(find.byKey(const Key('replay-interval-1m')));
    await tester.pumpAndSettle();
    expect(fineRequests, ['1m']);
    expect(candles().length, 3);
    await showIntervals();
    await tester.tap(find.byKey(const Key('replay-interval-5m')));
    await tester.pumpAndSettle();
    expect(fineRequests, ['1m', '5m']);
    delayedMinute.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('توقف Replay'), findsNothing,
      reason: 'The obsolete request must not change the new selection');
    final speed = find.byKey(const Key('replay-speed-picker'));
    await tester.tap(speed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×').last);
    await tester.pumpAndSettle();
    final step = find.byTooltip('تقدم 5m');
    expect(step, findsOneWidget);
    expect(candles().length, 3);
    await tester.tap(step);
    await tester.pumpAndSettle();
    expect(candles().length, 4);
    expect(candles().last.high, 105);
    expect(candles().last.close, 104);
    expect(fineRequests, ['1m', '5m']);
    await showIntervals();
    await tester.tap(find.byKey(const Key('replay-interval-auto')));
    await tester.pumpAndSettle();
    expect(candles().length, 3);
    expect(find.byTooltip('تقدم شمعة'), findsOneWidget);

    await showIntervals();
    await tester.tap(find.byKey(const Key('replay-interval-5m')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(step);
      await tester.pumpAndSettle();
    }
    expect(candles().length, 4, reason: 'Only the verified parent was committed');
    expect(candles().last.close, 109);
    expect(find.textContaining('فجوة بين شمعتين على الشارت'), findsOneWidget);
    expect(fineRequests, ['1m', '5m', '5m'],
      reason: 'The next available candle is after a gap, so do not request it');
    final nextButton = tester.widget<IconButton>(find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'تقدم 5m',
    ));
    expect(nextButton.onPressed, isNull);

    // Close Replay explicitly rather than implicitly dropping a partial bar.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    expect(find.text('الإطار الزمني'), findsOneWidget);
    final daily = find.byKey(const Key('timeframe-option-1D'));
    await tester.ensureVisible(daily);
    await tester.pumpAndSettle();
    await tester.tap(daily);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    await showIntervals();
    expect(find.byKey(const Key('replay-interval-1m')), findsOneWidget);
    expect(find.byKey(const Key('replay-interval-1D')), findsNothing);
    await tester.tap(find.byKey(const Key('replay-interval-4h')));
    await tester.pumpAndSettle();
    expect(fineRequests.last, '4h');
    expect(candles().length, 3);
    await tester.tap(find.byTooltip('تقدم 4h'));
    await tester.pumpAndSettle();
    expect(candles().length, 4);
    expect(candles().last.high, 105,
      reason: 'The daily high is visible only after the corresponding update');
    expect(candles().last.close, 104);
    await tester.tap(find.byTooltip('إغلاق Replay'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timeframe-picker')));
    await tester.pumpAndSettle();
    final monthly = find.byKey(const Key('timeframe-option-1M'));
    await tester.ensureVisible(monthly);
    await tester.pumpAndSettle();
    await tester.tap(monthly);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    await showIntervals();
    expect(find.byKey(const Key('replay-interval-4h')), findsNothing);
    expect(find.byKey(const Key('replay-interval-1m')), findsNothing);
    await tester.tap(find.byKey(const Key('replay-interval-1D')));
    await tester.pumpAndSettle();
    final dayStep = find.byTooltip('تقدم يوم');
    expect(candles().length, 3);
    for (var i = 0; i < 29; i++) {
      await tester.tap(dayStep);
      await tester.pump();
    }
    expect(candles().length, 4);
    expect(candles().last.high, 105, reason: 'Day 30 is not visible yet');
    expect(candles().last.close, 104);
    await tester.tap(dayStep);
    await tester.pumpAndSettle();
    expect(candles().length, 4, reason: 'April commits once, not once per day');
    expect(candles().last.high, 110);
    expect(candles().last.close, 109);
    expect(fineRequests.sublist(fineRequests.length - 2), ['1d', '1d']);
    await tester.tap(dayStep);
    await tester.pumpAndSettle();
    expect(candles().length, 5, reason: 'Next step reveals only May 1');
    expect(candles().last.high, 105);
    expect(candles().last.close, 104);
    expect(tester.takeException(), isNull);
  });

  testWidgets('verified Binance candles enable Replay training in same chart',
      (tester) async {
    // Reuse the fixed, known-good Binance fixture from widget_test.dart,
    // which already proves the real chart and Replay entry point work.
    final client = MockClient((request) async {
      expect(request.url.host, 'api.binance.com');
      expect(request.url.path, '/api/v3/klines');
      expect(request.url.queryParameters['symbol'], 'BTCUSDT');
      return http.Response(jsonEncode([
        [1700000000000, '35000', '35200', '34700', '35100', '1', 1700000899999],
        [1700000900000, '35100', '35300', '35000', '35250', '1', 1700001799999],
        [1700001800000, '35250', '35400', '35100', '35300', '1', 1700002699999],
        [1700002700000, '35300', '35500', '35200', '35400', '1', 1700003599999],
      ]), 200);
    });
    final controller = MarketController(api: MarketApi(client: client));
    addTearDown(controller.dispose);

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(TradeLabApp(controller: controller));
    // This matches the already-passing Binance chart widget test. Keep
    // SQLite FFI inactive until the real market-data chart has initialized.
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('symbol-picker')), findsOneWidget);
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();
    // Stop waiting once verified broker bars have actually been rendered.
    // A bounded readiness check produces a specific failure instead of
    // ever waiting for unrelated refresh animations to settle.
    for (var attempt = 0;
        attempt < 40 &&
            find.byKey(const Key('chart-source-empty')).evaluate().isNotEmpty;
        attempt++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('شموع Binance'), findsOneWidget);
    expect(find.byKey(const Key('chart-source-empty')), findsNothing,
        reason: 'Expected verified Binance candles before entering Replay');
    // Archive persistence is a separate concern. Activate FFI only after
    // the chart has finished source loading and is safe to enter Replay.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-play-pause')), findsOneWidget);
    expect(find.byKey(const Key('replay-speed-picker')), findsOneWidget);
    final bar = find.byKey(const Key('replay-compact-bar'));
    final more = find.byKey(const Key('replay-options'));
    final sheet = find.byKey(const Key('replay-options-sheet'));
    final order = find.byKey(const Key('replay-practice-order'));
    final firstAvailable = find.byKey(const Key('replay-first-available'));
    final returnCurrent = find.byKey(const Key('replay-return-to-current'));
    final chart = find.byKey(const Key('chart-gesture-area'));
    for (final width in [320.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).height, 49);
      for (final control in [
        find.byTooltip('رجوع شمعة'), find.byTooltip('تقدم شمعة'),
        find.byKey(const Key('replay-play-pause')),
        find.byKey(const Key('replay-speed-picker')),
        find.byKey(const Key('replay-pick-in-session')), more,
      ]) {
        final rect = tester.getRect(control);
        final toolbar = tester.getRect(bar);
        expect(rect.left, greaterThanOrEqualTo(toolbar.left));
        expect(rect.right, lessThanOrEqualTo(toolbar.right));
        expect(rect.size.shortestSide, greaterThanOrEqualTo(44));
      }
      expect(order, findsNothing);
      expect(tester.takeException(), isNull);
    }
    final speed = find.byKey(const Key('replay-speed-picker'));
    await tester.tap(speed);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: speed, matching: find.text('2×')), findsOneWidget);
    final chartHeight = tester.getSize(chart).height;
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(tester.getSize(chart).height, chartHeight);
    expect(find.byKey(const Key('replay-position-slider')), findsOneWidget);
    List<TradeCandle> chartCandles() {
      final dynamic plot = tester.widget<CustomPaint>(
        find.descendant(of: chart, matching: find.byType(CustomPaint)).first,
      ).painter;
      return plot.candles as List<TradeCandle>;
    }
    expect(chartCandles(), hasLength(2));
    await tester.ensureVisible(firstAvailable);
    await tester.tap(firstAvailable);
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(1));
    expect(chartCandles().single.close, 35100);
    expect(sheet, findsNothing);
    await tester.tap(find.byTooltip('تقدم شمعة'));
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(2));
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.ensureVisible(order);
    await tester.tap(order);
    await tester.pumpAndSettle();
    expect(find.text('صفقة تدريب داخل Replay'), findsOneWidget);
    await tester.tap(find.byKey(const Key('replay-trade-confirm')));
    await tester.pumpAndSettle();

    final back = find.byTooltip('رجوع شمعة');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(2),
        reason: 'Stepping back must not delete the entry at candle two.');
    expect(find.text('هذه النقطة تسبق صفقات تدريب. اختر شمعة أحدث أو ابدأ جلسة جديدة.'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.textContaining('صفقاتي (1)'), findsOneWidget);
    final slider = find.byKey(const Key('replay-position-slider'));
    final apply = find.byKey(const Key('replay-position-apply'));
    final sliderBounds = tester.getRect(slider);
    final ltr = Directionality.of(tester.element(slider)) == TextDirection.ltr;
    await tester.tapAt(Offset(
      ltr ? sliderBounds.left + 14 : sliderBounds.right - 14,
      sliderBounds.center.dy,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('replay-position-trade-warning')), findsOneWidget);
    expect(tester.widget<TextButton>(apply).onPressed, isNull);
    expect(chartCandles(), hasLength(2));
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('تقدم شمعة'));
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(3));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(2),
        reason: 'It is safe to rewind to, but not before, the open entry.');

    final reselect = find.byKey(const Key('replay-pick-in-session'));
    await tester.tap(reselect);
    await tester.pumpAndSettle();
    final bounds = tester.getRect(chart);
    final dynamic painter = tester.widget<CustomPaint>(find.descendant(of: chart,
      matching: find.byType(CustomPaint)).first).painter;
    final viewport = painter.viewport as ChartViewport;
    final oldest = viewport.chartX(index: 0, candleCount: 2, plotWidth: bounds.width - 61);
    await tester.tapAt(Offset(bounds.left + oldest, bounds.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('هذه النقطة تسبق صفقات تدريب. اختر شمعة أحدث أو ابدأ جلسة جديدة.'),
      findsOneWidget);
    await tester.tap(find.byKey(const Key('replay-anchor-cancel')));
    await tester.pumpAndSettle();

    expect(find.textContaining('صفقاتي (1)'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.textContaining('صفقاتي (1)'), findsOneWidget);
    final random = tester.widget<ListTile>(find.byKey(const Key('replay-random-start')));
    expect(random.enabled, isFalse,
      reason: 'A trade at the current cutoff must not be rolled back by random selection.');
    expect(random.onTap, isNull);
    expect(tester.widget<ListTile>(firstAvailable).enabled, isFalse,
        reason: 'Returning to the first candle must not roll back a trade.');
    await tester.ensureVisible(find.byKey(const Key('replay-practice-list')));
    await tester.tap(find.byKey(const Key('replay-practice-list')));
    await tester.pumpAndSettle();
    expect(find.text('صفقات التدريب التاريخية'), findsOneWidget);
    expect(find.textContaining('مفتوحة'), findsWidgets);
    await tester.tap(find.text('إغلاق').last);
    await tester.pumpAndSettle();

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.ensureVisible(returnCurrent);
    await tester.tap(returnCurrent);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(bar, findsNothing);
    expect(chartCandles(), hasLength(4));
    expect(chartCandles().last.close, 35400);
    expect(find.byTooltip('تشغيل Replay داخل الشارت'), findsOneWidget);
    await tester.tap(find.byTooltip('تشغيل Replay داخل الشارت'));
    await tester.pumpAndSettle();
    expect(chartCandles(), hasLength(2));
    final play = find.byKey(const Key('replay-play-pause'));
    await tester.tap(play);
    await tester.pump(const Duration(milliseconds: 325));
    expect(chartCandles(), hasLength(3));
    await tester.pump(const Duration(milliseconds: 325));
    expect(chartCandles(), hasLength(4));
    expect(tester.widget<IconButton>(play).tooltip, 'تشغيل');
    expect(tester.widget<IconButton>(play).onPressed, isNull,
        reason: 'Playback stops on the final candle, not one timer tick later.');
    expect(find.byKey(const Key('chart-gesture-area')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

}
