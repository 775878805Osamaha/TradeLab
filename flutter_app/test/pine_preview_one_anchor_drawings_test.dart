import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const plot = Size(120, 100);
  const viewport = ChartViewport(barWidth: 12, rightMarginBars: 2);
  const scale =
      ChartPriceScale(50, 200, 100, logarithmic: true, inverted: true);
  const times = [1000, 2000, 4000, 5000, 8000, 9000, 10000, 11000];
  const anchor = (openUtcMs: 5000, price: 100.0);

  test('one-anchor projections and hit regions share the revealed time grid',
      () {
    final vertical = PineWitnessTrend(anchor, anchor,
        kind: PineWitnessDrawingKind.values.byName('vertical'));
    final ray = PineWitnessTrend(anchor, anchor,
        kind: PineWitnessDrawingKind.values.byName('horizontalRay'));
    final x =
        viewport.chartX(index: 3, plotWidth: 120, candleCount: times.length);
    final y = scale.y(anchor.price);

    final v = PineWitnessDrawingProjection.project(
        vertical, times, viewport, scale, plot)!;
    final r = PineWitnessDrawingProjection.project(
        ray, times, viewport, scale, plot)!;
    expect((v.first, v.last), (Offset(x, 0), Offset(x, 100)));
    expect((r.first, r.last), (Offset(x, y), Offset(120, y)));
    expect(ray.hitBody(Offset(x - 11, y), r.first, r.last, scale), isFalse);
    expect(ray.hitBody(Offset(x + 11, y), r.first, r.last, scale), isTrue);
    expect(vertical.hitBody(Offset(x, 90), v.first, v.last, scale), isTrue);
    expect(
        vertical.controlPoints(v.first, v.last, plot, null), [Offset(x, 50)]);
    expect(ray.controlPoints(r.first, r.last, plot, null), [Offset(x, y)]);

    for (final drawing in [vertical, ray]) {
      // The anchor has not been revealed, even though a later input tape
      // elsewhere may contain it. Neither tool may paint or be selected.
      final prefix = times.take(3).toList();
      expect(drawing.endpoints(prefix, viewport, scale, plot), isNull);
      expect(
          PineWitnessDrawingProjection.project(
              drawing, prefix, viewport, scale, plot),
          isNull);
    }
    // An anchor left of the viewport can still own the ray extending right.
    // Do not pin the hidden anchor or the time-only marker to the edge.
    const narrow = Size(46, 100);
    expect(vertical.endpoints(times, viewport, scale, narrow), isNull);
    final left = PineWitnessDrawingProjection.project(
        ray, times, viewport, scale, narrow)!;
    expect(left.first.dx, lessThan(0));
    expect(left.last, Offset(narrow.width, y));
    expect(
      PineWitnessTrend.nearestVisibleHandle(const Offset(0, 60), narrow,
          ray.controlPoints(left.first, left.last, narrow, null)),
      isNull,
    );

    const scrolled =
        ChartViewport(barWidth: 12, scrollBars: 11, rightMarginBars: 2);
    expect(vertical.endpoints(times, scrolled, scale, plot), isNull);
    expect(ray.endpoints(times, scrolled, scale, plot), isNull);
    final olderVertical =
        vertical.translated(times, scale, barDelta: -1, verticalPixels: 45)!;
    expect(olderVertical.first, (openUtcMs: 4000, price: anchor.price));
    expect(olderVertical.last, olderVertical.first);
    final movedRay =
        ray.translated(times, scale, barDelta: 1, verticalPixels: 10)!;
    expect(movedRay.first.openUtcMs, 8000);
    expect(movedRay.first.price, closeTo(scale.price(y + 10), 1e-9));
    expect(movedRay.last, movedRay.first);
  });

  testWidgets('compact drawing tools place, edit, cancel, and undo one anchor',
      (tester) async {
    final candles = List.filled(60, const TradeCandle(110, 160, 90, 120));
    final times = List.generate(60, (i) => i * 60000);
    const plotKey = ValueKey('witness-drawing-plot');
    late ChartViewport view;
    late Size size;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            height: 450,
            child: PineViewportGesturePane(
              candles: candles,
              drawingWitness: true,
              revealedOpenUtcMs: times,
              witnessStyle: const PineViewportWitnessStyle(
                  reserveCompactLegend: true, editDrawings: true),
              plot: (v, _, s) {
                view = v;
                size = s;
                return const SizedBox.expand(key: plotKey);
              },
            ),
          ),
        ),
      ),
    ));
    final origin = tester.getTopLeft(find.byKey(plotKey));
    Future<void> place(String name, Offset point) async {
      await tester.tap(find.byTooltip('Drawing tools'));
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget, reason: "Drawing Tools must expose $name");
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      await tester.tapAt(origin + point);
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
    }

    dynamic painter() => tester
        .widget<CustomPaint>(find.byWidgetPredicate((w) =>
            w is CustomPaint &&
            w.painter.runtimeType.toString() == '_TrendPainter'))
        .painter;
    PineWitnessTrend line(int index) =>
        (painter().lines as List<PineWitnessTrend>)[index];
    Future<void> tap(Offset at) async {
      await tester.tapAt(origin + at);
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
    }

    double xOf(PineWitnessTrend drawing) => view.chartX(
        index: times.indexOf(drawing.first.openUtcMs),
        plotWidth: size.width,
        candleCount: times.length);
    Future<void> drag(Offset at, Offset by, {bool cancel = false}) async {
      final finger = await tester.startGesture(origin + at);
      await finger.moveBy(by / 2);
      await tester.pump();
      await finger.moveBy(by / 2);
      await tester.pump();
      if (cancel) {
        await finger.cancel();
      } else {
        await finger.up();
      }
      await tester.pumpAndSettle(const Duration(milliseconds: 360));
    }

    await place('Vertical line', const Offset(110, 105));
    final base = line(0);
    expect(base.kind.name, 'vertical');
    expect(base.first, base.last);
    final x = xOf(base);
    await tap(Offset(x, 65));
    expect(painter().selected, 0);
    await tap(Offset(size.width + 14, 110));
    expect(painter().selected, 0, reason: 'price ruler does not own selection');
    await tap(Offset(x, size.height + 8));
    expect(painter().selected, 0, reason: 'time ruler does not own selection');
    await drag(Offset(x, size.height / 2), const Offset(52, 40), cancel: true);
    expect(line(0), same(base));
    await drag(Offset(x, size.height / 2), const Offset(52, 40));
    final moved = line(0);
    expect(moved.first.openUtcMs, greaterThan(base.first.openUtcMs));
    expect(moved.first.price, base.first.price);
    expect(moved.first, moved.last);
    final undo = find.byWidgetPredicate(
        (w) => w is PreviewAction && w.label == 'Undo last drawing');
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(0), same(base));

    await tap(Offset(x, 65));
    Future<void> positionAction(String label) async {
      await tester.tap(find.byTooltip('Drawing style'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<void> visibility(String command) async {
      await tester.tap(find.byTooltip('Drawing tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(command));
      await tester.pumpAndSettle();
    }
    await visibility('Hide drawings');
    expect(find.byWidgetPredicate((w) => w is CustomPaint &&
        w.painter.runtimeType.toString() == '_TrendPainter'), findsNothing);
    await tap(Offset(x, 65));
    await drag(Offset(x, 65), const Offset(52, 0));
    expect(view.scrollBars, greaterThan(0), reason: 'hidden shape cannot own drag');
    await visibility('Show drawings');
    expect(line(0), same(base), reason: 'visibility is not a drawing edit');
    expect(painter().selected, isNull);
    await tester.tap(find.byTooltip('Reset chart view'));
    await tester.pumpAndSettle();
    await tap(Offset(x, 65));

    await positionAction('Lock drawing position');
    final locked = line(0);
    await drag(Offset(xOf(locked), size.height / 2), const Offset(52, 0));
    expect(line(0), same(locked), reason: 'locked handle passes drag to chart');
    expect(view.scrollBars, greaterThan(0));
    await positionAction('Unlock drawing position');
    await drag(Offset(xOf(locked), size.height / 2), const Offset(52, 0));
    expect(line(0).first.openUtcMs, greaterThan(locked.first.openUtcMs));
    await tester.tap(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(0), same(locked), reason: 'position lock is undoable');
    await tester.tap(find.byTooltip('Reset chart view'));
    await tester.pumpAndSettle();

    await place('Horizontal ray', const Offset(165, 135));
    final ray = line(1);
    expect(ray.kind.name, 'horizontalRay');
    expect(ray.first, ray.last);
    final rayX = xOf(ray);
    await tap(Offset(rayX - 24, 135));
    expect(painter().selected, isNull);
    await tap(Offset(rayX + 55, 135));
    expect(painter().selected, 1);
    await drag(Offset(rayX + 55, 135), const Offset(58, 45));
    final newRay = line(1);
    expect(newRay.first.price, lessThan(ray.first.price));
    expect(newRay.first.openUtcMs, greaterThan(ray.first.openUtcMs));
    expect(newRay.first, newRay.last);
    Future<void> clearDrawings() async {
      await tester.tap(find.byTooltip('Drawing tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear all drawings'));
      await tester.pumpAndSettle();
    }

    final retainedFirst = line(0);
    await clearDrawings();
    expect(find.text('Clear 2 drawings'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(line(0), same(retainedFirst));
    expect(line(1), same(newRay));
    await clearDrawings();
    await tester.tap(find.text('Clear 2 drawings'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is CustomPaint &&
        w.painter.runtimeType.toString() == '_TrendPainter'), findsNothing);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(0), same(retainedFirst));
    expect(line(1), same(newRay), reason: 'one undo restores the whole batch');
    Future<int> drawingPixels() async => (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      (painter() as CustomPainter).paint(canvas, size);
      final picture = recorder.endRecording();
      final image = await picture.toImage(size.width.ceil(), size.height.ceil());
      try {
        final bytes = (await image.toByteData())!;
        var count = 0;
        for (var i = 3; i < bytes.lengthInBytes; i += 4) {
          if (bytes.getUint8(i) != 0) count++;
        }
        return count;
      } finally {
        image.dispose();
        picture.dispose();
      }
    }))!;
    // A committed redo must not silently discard a draft channel.
    final redo = find.byWidgetPredicate(
        (w) => w is PreviewAction && w.label == 'Redo drawing change');
    expect(tester.widget<PreviewAction>(redo).onPressed, isNotNull);
    await place('Parallel channel', const Offset(110, 105));
    final draftPixels = await drawingPixels();
    await tester.tapAt(tester.getCenter(redo));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is CustomPaint &&
        w.painter.runtimeType.toString() == '_TrendPainter'), findsOneWidget,
        reason: 'redo cannot remove the draft and committed drawings');
    expect(await drawingPixels(), draftPixels,
        reason: 'redo must not erase the draft or restore committed history');
    expect(tester.widget<PreviewAction>(redo).onPressed, isNull);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(tester.widget<PreviewAction>(redo).onPressed, isNotNull);
    await tap(const Offset(110, 105));
    final firstAnchorPixels = await drawingPixels();
    await tap(const Offset(180, 120));
    expect(await drawingPixels(), greaterThan(firstAnchorPixels + 30),
        reason: 'the second provisional anchor paints its channel baseline');
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(await drawingPixels(), firstAnchorPixels);
    await tap(const Offset(220, 125));
    await tap(const Offset(260, 205));
    final channelLines = painter().lines as List<PineWitnessTrend>;
    expect(channelLines, hasLength(3),
        reason: 'undo should remove only the second provisional anchor');
    final channel = channelLines.last;
    expect(channel.kind, PineWitnessDrawingKind.channel);
    expect(xOf(channel), closeTo(110, view.barWidth / 2));
    expect(channel.channelAnchor, isNotNull);
    Future<void> captureDrawingOverlay(String name) async {
      final folder = Platform.environment['TRADELAB_CONSTRUCTION_DRAWINGS_RENDER'];
      if (folder == null) return;
      final overlay = painter() as CustomPainter;
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xfff7f9fc), BlendMode.src);
        overlay.paint(canvas, size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(size.width.ceil(), size.height.ceil());
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          File('$folder/$name.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
    }
    await captureDrawingOverlay('before-placement');
    await place('Ray', const Offset(105, 110));
    await tap(const Offset(185, 155));
    final placedRay = line(3);
    expect(placedRay.kind.name, 'ray');
    await place('Extended line', const Offset(95, 238));
    await tap(const Offset(170, 240));
    final extended = line(4);
    expect(extended.kind.name, 'extendedLine');
    await place('Cross line', const Offset(210, 292));
    final cross = line(5);
    expect(cross.kind.name, 'crossLine');
    expect(cross.first, cross.last);
    await tap(Offset(68, 292));
    expect(painter().selected, 5, reason: 'the cross horizontal arm owns taps');
    await tap(Offset(xOf(cross), 365));
    expect(painter().selected, 5, reason: 'the cross vertical arm owns taps');
    await drag(Offset(xOf(cross), 292), const Offset(42, -42));
    expect(line(5).first.openUtcMs, greaterThan(cross.first.openUtcMs));
    expect(line(5).first.price, greaterThan(cross.first.price));
    expect(line(5).first, line(5).last);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(5), same(cross));
    await tap(const Offset(36, 236));
    expect(painter().selected, 4, reason: 'extended stroke is selectable upstream');
    await tap(const Offset(266, 201));
    expect(painter().selected, 3, reason: 'ray stroke is selectable beyond B');
    await drag(const Offset(266, 201), const Offset(-35, 25));
    expect(line(3).first.openUtcMs, lessThan(placedRay.first.openUtcMs));
    expect(line(3).last.openUtcMs, lessThan(placedRay.last.openUtcMs));
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(3), same(placedRay));
    await tap(const Offset(43, 75));
    expect(painter().selected, isNull, reason: 'ray must not extend behind A');
    await captureDrawingOverlay('after-placement');
    await place('Ellipse', const Offset(25, 12));
    await tap(const Offset(103, 93));
    final ellipse = line(6);
    expect(ellipse.kind.name, 'ellipse');
    await tap(const Offset(62, 52));
    expect(painter().selected, 6, reason: 'ellipse interior owns selection');
    await tap(const Offset(26, 13));
    expect(painter().selected, isNot(6),
        reason: 'bounding corner is not part of ellipse fill');

    await place('Triangle', const Offset(213, 22));
    await tap(const Offset(307, 22));
    await tap(const Offset(257, 22));
    expect((painter().lines as List<PineWitnessTrend>), hasLength(7),
        reason: 'collinear third point must not commit');
    await tap(const Offset(260, 98));
    final triangle = line(7);
    expect(triangle.kind.name, 'triangle');
    await tap(const Offset(256, 56));
    expect(painter().selected, 7, reason: 'triangle interior owns selection');
    final thirdX = view.chartX(
        index: times.indexOf(triangle.channelAnchor!.openUtcMs),
        plotWidth: size.width, candleCount: times.length);
    await drag(Offset(thirdX, 98), const Offset(-46, 30));
    expect(line(7).first, triangle.first);
    expect(line(7).last, triangle.last);
    expect(line(7).channelAnchor, isNot(triangle.channelAnchor));
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(line(7), same(triangle));
    await captureDrawingOverlay('after-filled-shapes');
    expect(tester.takeException(), isNull);
  });
}
