import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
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

    Object? inspection() {
      final dynamic painter = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('pine-witness-crosshair'))).painter;
      return painter.inspection.value;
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
