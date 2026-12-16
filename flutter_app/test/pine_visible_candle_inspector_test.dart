import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

List<PineChartCandle> rows(int count) => List.generate(count, (i) {
      final open = 1764583200000 + (i * 2 + (i > 2 ? 3 : 0)) * 60000;
      return PineChartCandle(
        TradeCandle(
          100.0 + i,
          104.0 + i,
          98.0 + i,
          102.0 + i,
          sourceVolume: i == count - 2 ? null : 12.5,
        ),
        open,
        open + 60000,
        confirmed: i != count - 1,
      );
    });

void main() {
  test(
      'captures only actual visible market candles and survives later data replacement',
      () {
    final source = rows(25);
    final exact = source.map((r) => r.candle).toList();
    final opens = source.map((r) => r.openUtcMs).toList();
    const viewport = ChartViewport(barWidth: 13, scrollBars: 4);
    const width = 104.0;
    final centers = [
      for (int i = 0; i < source.length; i++)
        if (viewport.chartX(
                  index: i,
                  candleCount: source.length,
                  plotWidth: width,
                ) >=
                0 &&
            viewport.chartX(
                  index: i,
                  candleCount: source.length,
                  plotWidth: width,
                ) <
                width)
          i,
    ];
    final capture = PineVisibleCandleSnapshot.capture(
      revealed: source,
      market: exact,
      opens: opens,
      viewport: viewport,
      width: width,
      inspected: centers.first + 1,
    )!;
    expect(capture.rows, centers.map((i) => source[i]).toList());
    expect(capture.initialIndex, 1);
    final oldFirst = capture.rows.first;
    source[centers.first] = rows(1).first;
    expect(capture.rows.first, same(oldFirst));
    expect(
      PineVisibleCandleSnapshot.capture(
        revealed: source,
        market: exact,
        opens: opens,
        viewport: viewport,
        width: width,
      ),
      isNull,
    );
  });

  for (final ar in [false, true]) {
    testWidgets(
      'raw visible inspector navigates gaps and unconfirmed candles ar=$ar',
      (t) async {
        t.view.physicalSize = const Size(320, 720);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final market = rows(9);
        await t.pumpWidget(
          MaterialApp(
            locale: Locale(ar ? 'ar' : 'en'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('en'), Locale('ar')],
            theme: preview34Theme(Brightness.light),
            home: Scaffold(
              body: PineWorkspaceChart(
                lanes: const [],
                navigationWitness: true,
                drawingWitness: true,
                fillAvailableSpace: true,
                fullWitnessLabel: 'BTCUSDT',
                historicalCandles: market,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('preview34-inspect-visible-candles')));
        await t.pumpAndSettle();
        final prior = find.byKey(const Key('visible-candle-earlier'));
        final later = find.byKey(const Key('visible-candle-later'));
        String time(int ms) => DateTime.fromMillisecondsSinceEpoch(
              ms,
              isUtc: true,
            ).toIso8601String();
        expect(find.text(time(market.last.openUtcMs)), findsOneWidget);
        expect(
          find.text(
            ar
                ? 'شمعة غير مؤكدة في هذه اللقطة'
                : 'Unconfirmed in this snapshot',
          ),
          findsOneWidget,
        );
        expect(t.widget<PreviewAction>(later).onPressed, isNull);
        final mark = find.byKey(const Key('visible-candle-mark'));
        expect(t.widget<PreviewAction>(mark).onPressed, isNull);
        await t.tap(prior);
        await t.pumpAndSettle();
        expect(
          find.text(time(market[market.length - 2].openUtcMs)),
          findsOneWidget,
        );
        expect(find.text(ar ? 'غير متوفر' : 'Unavailable'), findsOneWidget);
        expect(
          find.text(market[market.length - 2].candle.close.toString()),
          findsOneWidget,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pumpAndSettle();
        expect(find.text(time(market.last.openUtcMs)), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.pumpAndSettle();
        await t.ensureVisible(mark);
        await t.tap(mark);
        await t.pumpAndSettle();
        expect(mark, findsNothing);
        final dynamic crosshair = t.widget<CustomPaint>(
          find.byKey(const Key('pine-witness-crosshair'))).painter;
        expect(crosshair.inspection.value, (
          index: market.length - 2, price: market[market.length - 2].candle.close));
        final originalView = crosshair.viewport;
        await t.tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('preview34-inspect-visible-candles')));
        await t.pumpAndSettle();
        expect(find.text(time(market[market.length - 2].openUtcMs)), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(crosshair.viewport, originalView);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Replay rewind retires a pending mark, then a fresh HA inspection uses raw close',
    (t) async {
      final market = rows(10);
      final count = ValueNotifier(9);
      addTearDown(count.dispose);
      await t.pumpWidget(MaterialApp(home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: count,
          builder: (context, revealed, child) => PineWorkspaceChart.replay(
            supplied: market,
            playback: PineReplayPlaybackFrame.fromReply(revealed, market.length, {
              'ok': true, 'cursor': revealed, 'length': market.length,
              'frame': <String,Object?>{
                'cursor': revealed, 'time_close': market[revealed - 1].closeUtcMs,
              },
              'drawings': <String,Object?>{},
            }),
            chartKind: ChartKind.heikinAshi,
            fullWitnessLabel: 'BINANCE:BTCUSDT',
            navigationWitness: true,
            drawingWitness: true,
            fillAvailableSpace: true,
          ),
        ),
      )));
      await t.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      final mark = key('visible-candle-mark');
      Future<void> open() async {
        await t.tap(find.byTooltip('Drawing tools'));
        await t.pumpAndSettle();
        final row = key('preview34-inspect-visible-candles');
        await t.ensureVisible(row);
        await t.tap(row);
        await t.pumpAndSettle();
      }
      dynamic crosshair() => t.widget<CustomPaint>(key('pine-witness-crosshair')).painter;
      Future<void> submit() async {
        await t.ensureVisible(mark);
        await t.tap(mark);
        await t.pumpAndSettle();
      }
      await open();
      count.value = 4;
      await t.pumpAndSettle();
      count.value = 9;
      await t.pumpAndSettle();
      await submit();
      expect(crosshair().inspection.value, isNull);
      expect(mark, findsNothing);

      count.value = 4;
      await t.pumpAndSettle();
      final viewport = crosshair().viewport;
      final pane = t.widget<PineViewportGesturePane>(find.byType(PineViewportGesturePane));
      expect(pane.revealedMarketCandles, market.take(4).toList());
      expect(pane.displayScaleCandles!.last.close, isNot(market[3].candle.close));
      await open();
      await submit();
      expect(crosshair().inspection.value, (index: 3, price: market[3].candle.close));
      expect(crosshair().viewport, viewport);
      expect(t.takeException(), isNull);
    });

}
