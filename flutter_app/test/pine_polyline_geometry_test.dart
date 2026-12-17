import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const times = [0, 10, 30, 40, 50, 100, 130, 180];
  const a = (openUtcMs: 10, price: 100.0);
  const b = (openUtcMs: 40, price: 150.0);
  const c = (openUtcMs: 100, price: 105.0);
  const d = (openUtcMs: 50, price: 70.0);
  const viewport = ChartViewport(barWidth: 23, rightMarginBars: 1);
  const plot = Size(240, 140);
  const scale = ChartPriceScale(50, 180, 140);
  const scope = (symbol: 'BTCUSDT', timeframe: '5m');

  test(
      'closed polyline draws one closing edge and optional fill, open path has tips',
      () {
    const polyline = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.polyline,
        extraPathAnchors: [c, d],
        polyClosed: true);
    final closed = PineWitnessDrawingProjection.project(
            polyline, times, viewport, scale, plot)!
        .chain!;
    expect(closed.segments.length, 4);
    expect(closed.segments.last, (closed.vertices.last, closed.vertices.first));
    final interior = closed.vertices.reduce((a, b) => a + b) / 4;
    expect(closed.hit(interior, width: 2, fill: true), isTrue);
    expect(closed.hit(interior, width: 2, fill: false), isFalse);

    const path = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.path,
        extraPathAnchors: [c, d],
        pathArrows: 3);
    final open = PineWitnessDrawingProjection.project(
            path, times, viewport, scale, plot)!
        .chain!;
    expect(open.segments.length, 3);
    expect(open.tips(2).length, 4);
    expect(open.tips(2).first.$1, open.vertices.first);
    expect(open.tips(2).last.$1, open.vertices.last);
    expect(open.hit(interior, width: 2, fill: true), isFalse);
    expect(
        PineWitnessDrawingProjection.project(
            path, times.take(5).toList(), viewport, scale, plot),
        isNull);
    final written =
        PineDrawingShelfCodec.encode(scope, [polyline, path], times);
    final restored = PineDrawingShelfCodec.decode(scope, written, times);
    expect(restored.first.polyClosed, isTrue);
    expect(restored.last.pathArrows, 3);
    expect(restored.last.extraPathAnchors, [c, d]);
  });

  test('reverses raw vertices with arrow and closure semantics intact', () {
    const path = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.path,
        extraPathAnchors: [c, d], pathArrows: 2);
    final reverse = PinePolylineGeometry.reversed(path)!;
    expect(PinePolylineGeometry.anchors(reverse), [d, c, b, a]);
    expect(reverse.pathArrows, 2);
    expect(PinePolylineGeometry.anchors(PinePolylineGeometry.reversed(reverse)!),
        [a, b, c, d]);
    expect(PinePolylineGeometry.reversed(path.copyWith(positionLocked: true)), isNull);
    const polygon = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.polyline,
        extraPathAnchors: [c], polyClosed: true);
    expect(PinePolylineGeometry.reversed(polygon)!.polyClosed, isTrue);
  });

  test('removing an interior vertex preserves endpoints and rejects invalid closure', () {
    const path = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.path, extraPathAnchors: [c, d], pathArrows: 3);
    final updated = PinePolylineGeometry.withoutInteriorPoint(path, 1)!;
    expect(PinePolylineGeometry.anchors(updated), [a, c, d]);
    expect(updated.pathArrows, 3);
    expect(PinePolylineGeometry.anchors(path), [a, b, c, d]);
    expect(PinePolylineGeometry.withoutInteriorPoint(path, 0), isNull);
    expect(PinePolylineGeometry.withoutInteriorPoint(path, 3), isNull);
    const closed = PineWitnessTrend(a, b, kind: PineWitnessDrawingKind.polyline,
        extraPathAnchors: [c], polyClosed: true);
    expect(PinePolylineGeometry.withoutInteriorPoint(closed, 1), isNull);
    const returning = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.path, extraPathAnchors: [a]);
    expect(PinePolylineGeometry.withoutInteriorPoint(returning, 1), isNull);
  });

  test(
      'local parser bounds vertex count, rejects duplicates and unknown coordinates',
      () {
    const path = PineWitnessTrend(a, b,
        kind: PineWitnessDrawingKind.path, extraPathAnchors: [c, d]);
    final raw = PineDrawingShelfCodec.encode(scope, [path], times);
    expect(
        () => PineDrawingShelfCodec.decode(scope, raw, times.take(5).toList()),
        throwsA(isA<PineDrawingShelfUnrevealed>()));
    final tampered = jsonDecode(raw) as Map;
    final record = (tampered['drawings'] as List).first as Map;
    record['vertices'] = List.filled(23, [100, 105]);
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(tampered), times),
        throwsFormatException);
    record['vertices'] = [
      [100, 105],
      [100, 105]
    ];
    expect(
        () => PineDrawingShelfCodec.decode(scope, jsonEncode(tampered), times),
        throwsFormatException);
    final moved =
        path.translated(times, scale, barDelta: 1, verticalPixels: 0)!;
    expect(moved.extraPathAnchors, [
      (openUtcMs: 130, price: 105.0),
      (openUtcMs: 100, price: 70.0),
    ]);
  });
}
