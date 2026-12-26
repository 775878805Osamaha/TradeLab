import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('measured bars use revealed ordinals independently from UTC gaps', () {
    const measured = PineWitnessTrend(
      (openUtcMs: 60000, price: 80),
      (openUtcMs: 1860000, price: 100),
      kind: PineWitnessDrawingKind.measure,
    );
    const times = [0, 60000, 1800000, 1860000];
    expect(measured.measurement(times), (
      delta: 20.0, percent: 25.0, milliseconds: 1800000, bars: 2,
    ));
    expect(measured.measurement(times.take(3).toList()), isNull);
    expect(measured.copyWith(first: measured.last, last: measured.first)
        .measurement(times), (
      delta: -20.0, percent: -20.0, milliseconds: -1800000, bars: -2,
    ));
    expect(measured.copyWith(last: (openUtcMs: 60000, price: 90))
        .measurement(times)?.bars, 0);
    expect(measured.copyWith(first: (openUtcMs: 60000, price: 0))
        .measurement(times)?.percent, isNull);
  });

  for (final inverted in [false, true]) {
    for (final dy in [48.0, -48.0]) {
      test('log plot pan preserves zoom (inverted=$inverted, dy=$dy)', () {
        final scale =
            ChartPriceScale(20, 260, 420, logarithmic: true, inverted: inverted);
        final moved = PineWitnessTicks.panPrice(scale, dy);
        expect(moved.usesLogarithmic, isTrue);
        expect(moved.inverted, inverted);
        expect(
          math.log(moved.maximum / moved.minimum),
          closeTo(math.log(scale.maximum / scale.minimum), 1e-12),
        );
        for (final price in [30.0, 80.0, 150.0, 220.0]) {
          expect(moved.y(price) - scale.y(price), closeTo(dy, 1e-10));
        }
        final undone = PineWitnessTicks.panPrice(moved, -dy);
        expect(undone.minimum, closeTo(scale.minimum, 1e-12));
        expect(undone.maximum, closeTo(scale.maximum, 1e-11));
      });
    }
  }

  test('bad log domains and non-finite translated bounds never switch modes', () {
    const scale = ChartPriceScale(20, 260, 420, logarithmic: true);
    const invalid = ChartPriceScale(0, 260, 420, logarithmic: true);
    expect(PineWitnessTicks.panPrice(scale, -1e9), same(scale));
    expect(PineWitnessTicks.panPrice(scale, 1e9), same(scale));
    expect(PineWitnessTicks.panPrice(scale, double.nan), same(scale));
    expect(PineWitnessTicks.panPrice(invalid, 30), same(invalid));
  });

  test('linear displacement stays exact and relative axes still fail closed', () {
    const linear = ChartPriceScale(20, 260, 420, inverted: true);
    final moved = PineWitnessTicks.panPrice(linear, 48);
    expect(moved.usesLogarithmic, isFalse);
    expect(moved.maximum - moved.minimum, closeTo(240, 1e-12));
    expect(moved.y(100) - linear.y(100), closeTo(48, 1e-10));
    const relative = ChartPriceScale(20, 260, 420,
        referenceMode: ChartPriceReferenceMode.percent, referencePrice: 100);
    expect(PineWitnessTicks.panPrice(relative, 48), same(relative));
  });

  test(
      'named Fibonacci levels affect market-price projection, not anchor identity',
      () {
    final levels = PineWitnessFibLevels(
      [0, .2, .4, .55, .65, .8, 1.2],
      ['', '', '', 'Desk', '', '', 'Extension'],
    );
    const first = (openUtcMs: 0, price: 100.0);
    const last = (openUtcMs: 60000, price: 200.0);
    final drawing = const PineWitnessTrend(first, last,
            kind: PineWitnessDrawingKind.fibonacci)
        .copyWith(levels: levels);
    const scale =
        ChartPriceScale(50, 250, 260, logarithmic: true, inverted: true);
    final named = drawing
        .fibonacci(const Offset(12, 40), const Offset(60, 60), scale)
        .singleWhere((slot) => slot.name == 'Desk');
    expect(named.price, closeTo(155, 1e-10));
    expect(named.from.dy, closeTo(scale.y(155), 1e-10));
    expect(drawing.first, first);
    expect(drawing.last, last);
    expect(
        () => PineWitnessFibLevels([0, 0, .4, .55, .65, .8, 1], levels.names),
        throwsFormatException);
    expect(
        () => PineWitnessFibLevels(
            [0, .2, .4, .55, .65, .8, 1.2], ['', '', '', '\u202e', '', '', '']),
        throwsFormatException);
  });

  test('whole channel translation is ordinal, atomic and retains style', () {
    const channel = PineWitnessTrend(
      (openUtcMs: 0, price: 100),
      (openUtcMs: 60000, price: 125),
      channelAnchor: (openUtcMs: 300000, price: 160),
      kind: PineWitnessDrawingKind.channel,
      pattern: PineWitnessLinePattern.dotted,
    );
    const times = [0, 60000, 300000, 360000];
    const scale =
        ChartPriceScale(75, 275, 200, logarithmic: true, inverted: true);
    final moved =
        channel.translated(times, scale, barDelta: 1, verticalPixels: 20)!;
    expect(moved.first.openUtcMs, 60000);
    expect(moved.last.openUtcMs, 300000);
    expect(moved.channelAnchor!.openUtcMs, 360000);
    expect(moved.pattern, PineWitnessLinePattern.dotted);
    for (final (before, after) in [
      (channel.first, moved.first),
      (channel.last, moved.last),
      (channel.channelAnchor!, moved.channelAnchor!),
    ]) {
      expect(scale.y(after.price) - scale.y(before.price), closeTo(20, 1e-9));
    }
    expect(channel.translated(times, scale, barDelta: 2, verticalPixels: 20),
        isNull);
    expect(
        channel.translated(times.take(2).toList(), scale,
            barDelta: 0, verticalPixels: 20),
        isNull);
  });

  test('three-point channel projects both rails and fences the third anchor',
      () {
    const drawing = PineWitnessTrend(
      (openUtcMs: 0, price: 120),
      (openUtcMs: 60000, price: 145),
      kind: PineWitnessDrawingKind.channel,
      channelAnchor: (openUtcMs: 120000, price: 95),
    );
    const view = ChartViewport(barWidth: 12);
    const box = Size(300, 210);
    const times = [0, 60000, 120000];
    for (final scale in [
      const ChartPriceScale(80, 220, 210),
      const ChartPriceScale(80, 220, 210, logarithmic: true, inverted: true),
    ]) {
      expect(
          drawing.endpoints(times.take(2).toList(), view, scale, box), isNull);
      final main = drawing.endpoints(times, view, scale, box)!;
      final parallel = drawing.channelProjection(times, view, scale, box)!;
      expect((parallel.to - parallel.from).dx,
          closeTo((main.$2 - main.$1).dx, 1e-10));
      expect((parallel.to - parallel.from).dy,
          closeTo((main.$2 - main.$1).dy, 1e-10));
      expect(parallel.control.dy, closeTo(scale.y(95), 1e-10));
    }
  });

  test('Fibonacci levels use market prices, not log scale pixel averages', () {
    const fib = PineWitnessTrend(
      (openUtcMs: 60000, price: 160),
      (openUtcMs: 0, price: 100),
      kind: PineWitnessDrawingKind.fibonacci,
    );
    const viewport = ChartViewport(barWidth: 12);
    const scale = ChartPriceScale(
      90,
      180,
      200,
      logarithmic: true,
      inverted: true,
    );
    const plot = Size(200, 200);
    final (a, b) = fib.endpoints(const [0, 60000], viewport, scale, plot)!;
    final levels = fib.fibonacci(a, b, scale).toList();
    expect(levels.map((r) => r.ratio), PineWitnessTrend.retracementLevels);
    expect(levels.first.price, 160);
    expect(levels.last.price, 100);
    expect(levels[3].price, 130);
    expect(levels[3].from.dy, closeTo(scale.y(130), 1e-9));
    expect(levels[3].from.dy, isNot(closeTo((a.dy + b.dy) / 2, .01)));
    expect(levels[3].from.dx, lessThan(levels[3].to.dx));
    expect(fib.distanceTo(levels[3].from, a, b, scale: scale), 0);
    expect(fib.endpoints(const [0], viewport, scale, plot), isNull);
    final styled = fib.copyWith(strokeWidth: 3, levelMask: 1 << 3);
    expect(styled.fibonacci(a, b, scale).single.ratio, .5);
    expect(styled.strokeWidth, 3);
    expect(fib.fibonacci(a, b, scale).length, 7);
    final reversed = fib.copyWith(fibReverse: true);
    final mirrored = reversed.fibonacci(a, b, scale).toList();
    expect(mirrored[0].price, 100);
    expect(mirrored[1].price, closeTo(114.16, 1e-9));
    expect(mirrored[1].from.dy, closeTo(scale.y(114.16), 1e-9));
    expect(mirrored[3].price, 130);
    expect(mirrored.last.price, 160);
    expect(reversed.distanceTo(mirrored[1].from, a, b, scale: scale), 0);
    expect(reversed.first, fib.first);
    expect(reversed.last, fib.last);
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    const times = [0, 60000];
    final saved = PineDrawingShelfCodec.decode(scope,
        PineDrawingShelfCodec.encode(scope, [reversed], times), times).single;
    expect(saved.fibReverse, isTrue);
    expect(saved.fibonacci(a, b, scale).toList(), mirrored);
    final moved = styled.copyWith(last: (openUtcMs: 0, price: 90));
    expect(moved.strokeWidth, 3);
    expect(moved.levelMask, 1 << 3);

    expect(
      PineWitnessTrend.hasArea(PineWitnessDrawingKind.fibonacci, fib.first, (
        openUtcMs: 120000,
        price: fib.first.price,
      )),
      isFalse,
    );
  });

  test(
    'rectangle hit test uses four boundaries and Replay fences both anchors',
    () {
      const shape = PineWitnessTrend(
        (openUtcMs: 0, price: 150),
        (openUtcMs: 60000, price: 100),
        kind: PineWitnessDrawingKind.rectangle,
      );
      expect(
        shape.distanceTo(
          const Offset(19, 0),
          Offset.zero,
          const Offset(20, 30),
        ),
        0,
      );
      expect(
        shape.distanceTo(
          const Offset(10, 15),
          Offset.zero,
          const Offset(20, 30),
        ),
        10,
      );
      expect(
        shape.endpoints(
          const [0],
          const ChartViewport(barWidth: 12),
          const ChartPriceScale(90, 160, 100),
          const Size(100, 100),
        ),
        isNull,
      );
      const horizontal = PineWitnessTrend(
        (openUtcMs: 60000, price: 150),
        (openUtcMs: 60000, price: 150),
        kind: PineWitnessDrawingKind.horizontal,
      );
      const scale = ChartPriceScale(100, 200, 100);
      const viewport = ChartViewport(barWidth: 12);
      const plot = Size(100, 100);
      expect(horizontal.endpoints(const [0], viewport, scale, plot), isNull);
      expect(horizontal.endpoints(const [0, 60000], viewport, scale, plot), (
        const Offset(0, 50),
        const Offset(100, 50),
      ));
    },
  );

  test('filled rectangle, channel and Fibonacci are draggable from the body',
      () {
    const a = Offset(20, 40);
    const b = Offset(180, 60);
    const scale =
        ChartPriceScale(50, 250, 240, logarithmic: true, inverted: true);
    const first = (openUtcMs: 0, price: 100.0);
    const last = (openUtcMs: 60000, price: 200.0);
    const box =
        PineWitnessTrend(first, last, kind: PineWitnessDrawingKind.rectangle);
    expect(box.hitBody(const Offset(120, 75), a, const Offset(180, 100), scale),
        isTrue);
    expect(box.hitBody(const Offset(199, 75), a, const Offset(180, 100), scale),
        isFalse);
    const channel =
        PineWitnessTrend(first, last, kind: PineWitnessDrawingKind.channel);
    const rail = (
      from: Offset(20, 110),
      to: Offset(180, 130),
      control: Offset(140, 125),
    );
    expect(channel.hitBody(const Offset(130, 85), a, b, scale, parallel: rail),
        isTrue);
    expect(channel.hitBody(const Offset(19, 85), a, b, scale, parallel: rail),
        isFalse);
    expect(channel.hitBody(const Offset(130, 85), a, b, scale), isFalse);
    const fib =
        PineWitnessTrend(first, last, kind: PineWitnessDrawingKind.fibonacci);
    final y = (scale.y(100) + scale.y(150)) / 2;
    final masked = fib.copyWith(levelMask: (1 << 0) | (1 << 3));
    expect(masked.hitBody(Offset(120, y), a, b, scale), isTrue);
    expect(masked.hitBody(Offset(19, y), a, b, scale), isFalse);
    final one = fib.copyWith(levelMask: 1 << 0);
    expect(one.hitBody(Offset(120, y), a, b, scale), isFalse);
  });

  test('nearest visible handle wins, including the rounded reach at clip edges',
      () {
    const plot = Size(100, 100);
    const point = Offset(20, 20);
    expect(
        PineWitnessTrend.nearestVisibleHandle(
            point, plot, const [Offset(29, 20), Offset(20, 21)])?.index,
        1);
    expect(
        PineWitnessTrend.nearestVisibleHandle(const Offset(97, 50), plot,
            const [Offset(101, 50), Offset(100, 50)])?.index,
        1);
    expect(
        PineWitnessTrend.nearestVisibleHandle(
            point, plot, const [Offset(32, 20)])?.index,
        0);
    expect(
        PineWitnessTrend.nearestVisibleHandle(
            point, plot, const [Offset(32.01, 20)]),
        isNull);
    expect(
        PineWitnessTrend.draggedHandle(
            const Offset(20, 21), point, const Offset(45, 28)),
        const Offset(45, 29));
  });

  testWidgets(
    'compact tool drawing selection and shared logarithmic/inverted transform',
    (tester) async {
      late ChartPriceScale seen;
      final candles = List.generate(
        60,
        (_) => const TradeCandle(100, 180, 90, 120),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                height: 450,
                child: PineViewportGesturePane(
                  candles: candles,
                  drawingWitness: true,
                  witnessStyle: const PineViewportWitnessStyle(
                    reserveCompactLegend: true,
                    calendarGrid: true,
                    editDrawings: true,
                  ),
                  revealedOpenUtcMs: List.generate(60, (i) => i * 60000),
                  plot: (_, scale, __) {
                    seen = scale;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> choose(String menu, String label) async {
        await tester.tap(find.byTooltip(menu));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await choose('Drawing tools', 'Horizontal line');
      await tester.tapAt(const Offset(150, 165));
      // Let the real double-tap recognition window expire before selecting.
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      await tester.tapAt(const Offset(240, 165));
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      final delete = find.byWidgetPredicate(
          (w) => w is PreviewAction && w.label == 'Delete selected drawing');
      expect(tester.widget<PreviewAction>(delete).onPressed, isNotNull);
      final interrupted = await tester.startGesture(const Offset(240, 165));
      await interrupted.moveBy(const Offset(0, 28));
      await interrupted.moveBy(const Offset(0, 44));
      await tester.pump();
      await interrupted.cancel();
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      await tester.tapAt(const Offset(40, 345)); // deselect
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      expect(tester.widget<PreviewAction>(delete).onPressed, isNull);
      await tester.tapAt(const Offset(240, 165)); // original geometry
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      expect(tester.widget<PreviewAction>(delete).onPressed, isNotNull);

      await tester.dragFrom(const Offset(240, 165), const Offset(0, 44));
      await tester.pumpAndSettle();
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(tester.widget<PreviewAction>(delete).onPressed, isNull);

      await choose('Price scale', 'Logarithmic');
      expect(seen.usesLogarithmic, isTrue);
      expect(seen.price(seen.y(120)), closeTo(120, 1e-9));
      expect(
        PineWitnessCalendarGrid.price(
          seen,
          seen.height,
          includeLogarithmic: true,
        ),
        isNotEmpty,
      );
      await choose('Price scale', 'Invert price scale');
      expect(seen.inverted, isTrue);
      expect(seen.y(180), greaterThan(seen.y(90)));
      expect(seen.price(seen.y(120)), closeTo(120, 1e-9));

      final reset = find.byWidgetPredicate(
          (w) => w is PreviewAction && w.label == 'Reset chart view');
      expect(tester.getSize(reset).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(reset).height, greaterThanOrEqualTo(44));
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(seen.usesLogarithmic, isTrue, reason: 'Reset view preserves scale mode');
      expect(seen.inverted, isTrue, reason: 'Reset view preserves scale mode');
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 280.0]) {
    testWidgets('selected drawing actions fit a ${width.toInt()}dp pane',
        (tester) async {
      final candles = List.filled(60, const TradeCandle(100, 180, 90, 120));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 450,
              child: PineViewportGesturePane(
                candles: candles,
                drawingWitness: true,
                witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true,
                  editDrawings: true,
                ),
                revealedOpenUtcMs: List.generate(60, (i) => i * 60000),
                plot: (viewport, scale, size) => const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ));

      Future<void> press(String label) async {
        await tester.tap(find.byTooltip(label).hitTestable());
        await tester.pumpAndSettle(const Duration(milliseconds: 360));
      }

      await press('Drawing tools');
      expect(find.text('Trend line'), findsOneWidget);
      await tester.tap(find.text('Horizontal line'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(116, 165));
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      await tester.tapAt(const Offset(164, 165));
      await tester.pumpAndSettle(const Duration(milliseconds: 360));

      final label = width < 308 ? 'Selected drawing' : 'Drawing style';
      final menu = find.byTooltip(label).hitTestable();
      expect(menu, findsOneWidget);
      final reset = find.byTooltip('Reset chart view').hitTestable();
      expect(reset, findsOneWidget);
      expect(tester.getRect(reset).right, lessThanOrEqualTo(width));
      expect(tester.getSize(reset).width, 44);
      expect(tester.getSize(reset).height, 44);

      if (width < 308) {
        await press(label);
        await tester.tap(find.text('Delete selected drawing'));
        await tester.pumpAndSettle();
        expect(find.byTooltip(label), findsNothing);
      } else {
        await press('Delete selected drawing');
        final button = find.byWidgetPredicate((widget) =>
            widget is PreviewAction && widget.label == 'Delete selected drawing');
        expect(tester.widget<PreviewAction>(button).onPressed, isNull);
      }

      // The folded trend shortcut remains usable, including deliberate
      // cancellation after the first anchor.
      await press('Drawing tools');
      await tester.tap(find.text('Trend line'));
      await tester.pumpAndSettle();
      final draw = find.byWidgetPredicate((widget) =>
          widget is PreviewAction && widget.label == 'Drawing tools');
      expect(tester.widget<PreviewAction>(draw).selected, isTrue);
      await tester.tapAt(const Offset(116, 165));
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
      await press('Drawing tools');
      await tester.tap(find.text('Cancel drawing placement'));
      await tester.pumpAndSettle();
      expect(tester.widget<PreviewAction>(draw).selected, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

}
