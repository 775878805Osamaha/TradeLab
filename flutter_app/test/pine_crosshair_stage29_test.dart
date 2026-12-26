import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';

void main() {
  testWidgets('compact OHLC and volume follow the inspected revealed candle',
      (tester) async {
    final bars = List.generate(80, (i) =>
        TradeCandle(110 + i / 4, 160 + i / 4, 90 + i / 4, 120 + i / 4));
    final volume = List.generate(80, (i) => (100 + i).toDouble());
    var plotBuilds = 0;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 360,
          height: 400,
          child: PineViewportGesturePane(
            candles: bars,
            revealedOpenUtcMs: List.generate(80, (i) => 1000 + i * 60000),
            witnessStyle: PineViewportWitnessStyle(
              reserveCompactLegend: true,
              chrome: PineViewportWitnessChrome(
                title: 'BTC', volumeUnit: 'BTC', revealedVolumes: volume,
              ),
            ),
            plot: (_, __, ___) {
              plotBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ));
    PineWitnessLegendPainter legend() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<PineWitnessLegendPainter>()
        .single;
    expect(legend().candle, same(bars.last));
    expect(legend().volume, volume.last);
    final initialBuilds = plotBuilds;
    final hold = await tester.startGesture(const Offset(123, 165));
    await tester.pump(const Duration(milliseconds: 550));
    final dynamic crosshair = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('pine-witness-crosshair')),
    ).painter;
    final int index = crosshair.inspection.value.index;
    expect(index, lessThan(bars.length - 1));
    expect(legend().candle, same(bars[index]));
    expect(legend().volume, volume[index]);
    await hold.moveBy(const Offset(30, 0));
    await tester.pump();
    final int moved = crosshair.inspection.value.index;
    expect(moved, greaterThan(index));
    expect(legend().candle, same(bars[moved]));
    expect(plotBuilds, initialBuilds, reason: 'inspection rebuilds only the legend');
    await hold.up();
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('compact historical crosshair renders a wider dated UTC badge',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 240,
          height: 330,
          child: PineViewportGesturePane(
            candles: List.filled(42, const TradeCandle(110, 160, 90, 120)),
            revealedOpenUtcMs: List.generate(42, (i) =>
              DateTime.utc(2025, 12, 3 + i, 2, 5).millisecondsSinceEpoch),
            witnessStyle: PineViewportWitnessStyle(
              reserveCompactLegend: true,
              chrome: PineViewportWitnessChrome(title: 'BTC', volumeUnit: 'BTC'),
            ),
            plot: (_, __, ___) => const SizedBox.expand(),
          ),
        ),
      ),
    ));
    await tester.tapAt(const Offset(130, 120));
    await tester.pump(const Duration(milliseconds: 350));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byWidgetPredicate((widget) => widget is RepaintBoundary &&
          widget.child?.key == const ValueKey('pine-witness-crosshair')),
    );
    final opaque = await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        var count = 0;
        for (var x = 0; x < 176; x++) {
          if (pixels.getUint8((312 * image.width + x) * 4 + 3) > 240) count++;
        }
        return count;
      } finally {
        image.dispose();
      }
    });
    debugPrint('compact crosshair badge raster width: $opaque px');
    expect(opaque, greaterThan(50), reason: 'axis paints the date and time, not a five-character tick');
  });

  testWidgets('compact hold owns only its original surface without drawing tools',
      (tester) async {
    Future<void> mount({required bool drawings, required int revision}) =>
        tester.pumpWidget(MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 500,
              height: 330,
              child: PineViewportGesturePane(
                key: ValueKey(revision),
                candles: List.filled(90, const TradeCandle(110, 160, 90, 120)),
                drawingWitness: drawings,
                witnessStyle: const PineViewportWitnessStyle(reserveCompactLegend: true),
                plot: (_, __, ___) => const SizedBox.expand(),
              ),
            ),
          ),
        ));

    ({int index, double price})? inspection() {
      final dynamic painter = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('pine-witness-crosshair'))).painter;
      return painter.inspection.value as ({int index, double price})?;
    }

    await mount(drawings: true, revision: 0);
    final ruler = await tester.startGesture(const Offset(470, 120));
    await tester.pump(const Duration(milliseconds: 550));
    await ruler.moveTo(const Offset(390, 120));
    await tester.pump();
    expect(inspection(), isNull, reason: 'ruler cannot turn into plot inspection');
    await ruler.up();
    await tester.pump(const Duration(milliseconds: 320));

    await mount(drawings: false, revision: 1);
    final plot = await tester.startGesture(const Offset(180, 120));
    await tester.pump(const Duration(milliseconds: 550));
    final initial = inspection();
    expect(initial, isNotNull, reason: 'inspection does not require drawing tools');
    await plot.moveBy(const Offset(24, 13));
    await tester.pump();
    expect(inspection(), isNot(initial));
    final inside = inspection()!;
    await plot.moveTo(const Offset(485, -20));
    await tester.pump();
    final atUpperRight = inspection()!;
    expect(atUpperRight.index, 89, reason: 'snap to last revealed candle');
    expect(atUpperRight.price, greaterThan(inside.price));
    await plot.moveTo(const Offset(-30, 360));
    await tester.pump();
    final atLowerLeft = inspection()!;
    expect(atLowerLeft.index, lessThan(atUpperRight.index));
    expect(atLowerLeft.price, lessThan(inside.price));
    await plot.up();
    await tester.pump(const Duration(milliseconds: 320));
  });

  testWidgets('crosshair repaints alone and clears on rewind', (tester) async {
    final bars = List.generate(
      90,
      (i) => TradeCandle(
        90 + i.toDouble(),
        100 + i.toDouble(),
        80 + i.toDouble(),
        95 + i.toDouble(),
      ),
    );
    Widget pane(int length) => MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 520,
          height: 300,
          child: PineViewportGesturePane(
            candles: bars.take(length).toList(),
            revealedOpenUtcMs: List.generate(length, (i) => 1000 + i * 60000),
            drawingWitness: true,
            plot: (viewport, span, scale) => const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pumpWidget(pane(90));
    final crosshair = find.byKey(const ValueKey('pine-witness-crosshair'));
    final render = tester.renderObject<RenderCustomPaint>(crosshair);
    // IconButton contributes its own CustomPaint objects. Inspect exactly the
    // two chart layers, never Material's incidental decorations.
    final rulers = find.byKey(const ValueKey('pine-witness-rulers'));
    final painters = find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint &&
          (widget.key == const ValueKey('pine-witness-rulers') ||
              widget.key == const ValueKey('pine-witness-crosshair')),
    );
    final rulerRender = tester.renderObject<RenderCustomPaint>(rulers);
    const point = Offset(200, 120);
    final inspectors = [
      for (final e in painters.evaluate()) (e.widget as CustomPaint).painter,
    ];
    expect(inspectors.whereType<CustomPainter>().length, 2);

    final gesture = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveBy(const Offset(33, 24));
    // No build is involved; the stable painter marks just its render layer.
    expect(render.debugNeedsPaint, isTrue);
    expect(rulerRender.debugNeedsPaint, isFalse);
    await tester.pump();
    final after = [
      for (final e in painters.evaluate()) (e.widget as CustomPaint).painter,
    ];
    expect(after.length, inspectors.length);
    for (var i = 0; i < after.length; i++) {
      expect(identical(after[i], inspectors[i]), isTrue);
    }

    await tester.pumpWidget(pane(60));
    final afterRewind = tester.renderObject<RenderCustomPaint>(crosshair);
    expect(afterRewind.debugNeedsPaint, isFalse);
    // Rewinding replaces the ordinal window, not Flutter's held recognizer.
    // Continuing the old contact must not publish an inspection on new data.
    await gesture.moveBy(const Offset(18, 11));
    expect(afterRewind.debugNeedsPaint, isFalse);
    await gesture.up();
    final fresh = await tester.startGesture(const Offset(180, 100));
    await tester.pump(const Duration(milliseconds: 550));
    await fresh.moveBy(const Offset(18, 11));
    expect(afterRewind.debugNeedsPaint, isTrue);
    await fresh.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
