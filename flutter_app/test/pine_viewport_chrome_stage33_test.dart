import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';

void main() {
  test('displayed-volume ownership is immutable and prefix-bounded', () {
    final input = <double>[0, 1, 2];
    final chrome = PineViewportWitnessChrome(
      title: 'Instrument',
      volumeUnit: 'unit',
      revealedVolumes: input,
    );
    input[1] = 400;
    expect(chrome.volumesFor(3), orderedEquals([0, 1, 2]));
    expect(chrome.volumesFor(2), isNull);
    expect(() => chrome.volumesFor(3)![0] = 5, throwsUnsupportedError);
    for (final v in [-1.0, double.infinity, double.nan]) {
      expect(
        PineViewportWitnessChrome(
          title: 'Instrument',
          volumeUnit: 'unit',
          revealedVolumes: [0, v],
        ).volumesFor(2),
        isNull,
      );
    }
    expect(PineWitnessVolumePainter.physicalHeight(0, 10, 826), 0);
    expect(PineWitnessVolumePainter.physicalHeight(20, 20, 826), 206);
    expect(PineWitnessVolumePainter.physicalHeight(20, 20, 1652), 413);
  });

  test('edge tick text uses only the exact observed UTC boundary', () {
    final times = [
      DateTime.utc(2026, 1, 1, 23, 45).millisecondsSinceEpoch,
      DateTime.utc(2026, 1, 2).millisecondsSinceEpoch,
    ];
    const vp = ChartViewport(barWidth: 80);
    expect(
      PineWitnessCalendarGrid.time(
        vp,
        150,
        times,
        edgeLabels: true,
      ).map((t) => PineWitnessTimeAxis.label(times, t.index)),
      ['23:45', '01/02'],
    );
    expect(
      PineWitnessTrend.distanceToSegment(
        const Offset(1, 3),
        Offset.zero,
        const Offset(5, 0),
      ),
      3,
    );
    expect(
      PineWitnessTrend.distanceToSegment(
        const Offset(8, 4),
        Offset.zero,
        const Offset(5, 0),
      ),
      5,
    );
  });

  final bars = List.generate(150, (i) => TradeCandle(100, 110, 90, 101));
  final times = List.generate(150, (i) => 60000 * i);
  final style = PineViewportWitnessStyle(
    initialPrice: const ChartPriceScale(80, 120, 234),
    calendarGrid: true,
    editDrawings: true,
    fling: true,
    chrome: PineViewportWitnessChrome(
      title: 'BTC · 1 · Binance',
      volumeUnit: 'BTC',
      revealedVolumes: List<double>.generate(150, (i) => i.toDouble()),
    ),
  );
  late ChartViewport observed;
  final PineViewportPlot plot = (view, scale, size) {
    observed = view;
    return const SizedBox.expand();
  };

  Future<void> scene(WidgetTester tester, {String identity = 'BTC/1'}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 480,
              height: 300,
              child: PineViewportGesturePane(
                candles: bars,
                revealedOpenUtcMs: times,
                plot: plot,
                drawingWitness: true,
                witnessStyle: style,
                seriesIdentity: identity,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'selected endpoints edit without scrolling; delete and series fencing',
    (tester) async {
      await scene(tester);
      await tester.tap(find.byTooltip('Trend line'));
      await tester.pump();
      await tester.tapAt(const Offset(151, 124));
      await tester.tapAt(const Offset(283, 220));
      await tester.pump();
      await tester.tap(find.byTooltip('Trend line')); // exit create mode
      await tester.pump();
      await tester.tapAt(const Offset(218, 172)); // select line
      await tester.pump(const Duration(milliseconds: 400));
      final button = find.ancestor(
        of: find.byTooltip('Delete selected drawing'),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      final before = observed;
      final sourceX = observed.chartX(
        index: observed.indexAt(x: 151, plotWidth: 416, candleCount: 150)!,
        plotWidth: 416,
        candleCount: 150,
      );
      await tester.dragFrom(Offset(sourceX, 124), const Offset(50, -35));
      await tester.pumpAndSettle();
      expect(
        observed,
        before,
        reason: 'editing an endpoint must not pan the plot',
      );
      await tester.tap(button);
      await tester.pump();
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      await scene(tester, identity: 'ETH/5');
      expect(tester.widget<IconButton>(button).onPressed, isNull);
    },
  );

  testWidgets('one-finger horizontal inertia stops on a new contact', (
    tester,
  ) async {
    await scene(tester);
    const anchor = Offset(180, 160);
    const pointer = 71;
    tester.binding.handlePointerEvent(
      const PointerDownEvent(pointer: pointer, position: anchor),
    );
    for (var i = 1; i <= 8; i++) {
      tester.binding.handlePointerEvent(
        PointerMoveEvent(
          pointer: pointer,
          position: anchor.translate(i * 10.0, 0),
          delta: const Offset(10, 0),
          timeStamp: Duration(milliseconds: i * 10),
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    tester.binding.handlePointerEvent(
      const PointerUpEvent(
        pointer: pointer,
        position: Offset(260, 160),
        timeStamp: Duration(milliseconds: 83),
      ),
    );
    await tester.pump();
    final released = observed;
    await tester.pump(const Duration(milliseconds: 120));
    expect(observed.scrollBars, greaterThan(released.scrollBars));
    expect(observed.barWidth, released.barWidth);
    final touch = await tester.startGesture(const Offset(250, 160));
    await tester.pump();
    final stopped = observed;
    await tester.pump(const Duration(milliseconds: 180));
    expect(observed, stopped);
    await touch.up();
    await tester.pumpAndSettle();
  });
}
