import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('invalid and near-vertical spans rebase without a zoom jump', () {
    final g = PineWitnessHorizontalScale();
    g.track(1, 100);
    g.track(2, 105);
    expect(g.update(2), 1);
    g.track(2, 121);
    expect(g.update(2), 1);
    g.track(2, 136);
    expect(g.update(2), 1);
    g.track(2, 154);
    expect(g.update(2), 1.5);
    g.track(2, double.nan);
    expect(g.update(2), 1.5);
    g.track(2, 148);
    expect(g.update(2), 1.5);
    g.release(2);
    expect(g.update(1), 1.5);
    g.rebase();
    expect(g.update(1), 1);
    g.release(1);
    expect(g.update(2, trackpadScale: 1.2), 1.2);
  });

  testWidgets(
    'vertical pinch keeps candle spacing, wide horizontal pinch zooms',
    (tester) async {
      final bars = List.generate(200, (i) => TradeCandle(90, 100, 80, 95));
      late ChartViewport visible;
      late double width;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 500,
              height: 320,
              child: PineViewportGesturePane(
                candles: bars,
                plot: (v, _, size) {
                  visible = v;
                  width = size.width;
                  return const ColoredBox(color: Colors.black);
                },
              ),
            ),
          ),
        ),
      );
      final initial = visible.barWidth;
      var p1 = await tester.startGesture(const Offset(200, 110), pointer: 1);
      var p2 = await tester.startGesture(const Offset(205, 190), pointer: 2);
      await p1.moveBy(const Offset(-3, -45));
      await p2.moveBy(const Offset(3, 45));
      await tester.pump();
      debugPrint(
        'stage27 vertical pinch spacing: $initial -> ${visible.barWidth}',
      );
      expect(visible.barWidth, initial);
      await p1.up();
      await tester.pump(const Duration(milliseconds: 320));
      await p2.up();
      await tester.pump(const Duration(milliseconds: 320));

      p1 = await tester.startGesture(const Offset(130, 150), pointer: 3);
      p2 = await tester.startGesture(const Offset(270, 150), pointer: 4);
      // Clear recognizer slop in both directions before sampling the anchor.
      for (var i = 0; i < 4; i++) {
        await p1.moveBy(const Offset(-6, 0));
        await p2.moveBy(const Offset(6, 0));
        await tester.pump();
      }
      const focus = 200.0;
      final anchor = visible.indexAt(
        x: focus,
        candleCount: bars.length,
        plotWidth: width,
      )!;
      double x() => visible.chartX(
        index: anchor,
        candleCount: bars.length,
        plotWidth: width,
      );
      final x0 = x(), scale = visible.barWidth;
      await p1.moveBy(const Offset(-20, 0));
      await p2.moveBy(const Offset(20, 0));
      await tester.pump();
      debugPrint(
        'stage27 horizontal pinch spacing: $scale -> ${visible.barWidth}',
      );
      expect(visible.barWidth, greaterThan(scale));
      expect(
        (x() - focus) / visible.barWidth,
        closeTo((x0 - focus) / scale, 1e-8),
      );
      await p2.up();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      expect(visible.barWidth, greaterThan(scale));
      await p1.up();
      await tester.pump(const Duration(milliseconds: 320));
    },
  );
}
