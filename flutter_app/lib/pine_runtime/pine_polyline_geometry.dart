part of 'pine_viewport_gesture_pane.dart';

/// A bounded manual sequence. Vertices are never interpolated into source
/// candle timestamps or inferred from highs, lows or a prediction.
final class PinePolylineGeometry {
  const PinePolylineGeometry(this.vertices, this.closed, this.arrows);
  static const maxVertices = 24;
  static const startArrow = 1, endArrow = 2;
  final List<Offset> vertices;
  final bool closed;
  final int arrows;

  static List<PineWitnessAnchor> anchors(PineWitnessTrend drawing) =>
      [drawing.first, drawing.last, ...drawing.extraPathAnchors];

  static bool valid(PineWitnessDrawingKind kind, List<PineWitnessAnchor> points,
      {required bool closed, required int arrows}) {
    if (!kind.isChain ||
        points.length < 2 ||
        points.length > maxVertices ||
        (closed &&
            (kind != PineWitnessDrawingKind.polyline ||
                points.toSet().length < 3)) ||
        (kind == PineWitnessDrawingKind.path
            ? arrows < 0 || arrows > 3
            : arrows != 0)) {
      return false;
    }
    if (closed && points.first == points.last) return false;
    for (var i = 0; i < points.length; i++) {
      if (!points[i].price.isFinite || (i > 0 && points[i] == points[i - 1]))
        return false;
    }
    return true;
  }

  static PineWitnessTrend? withoutInteriorPoint(PineWitnessTrend drawing, int i) {
    if (!drawing.kind.isChain) return null;
    final points = anchors(drawing);
    if (i <= 0 || i >= points.length - 1) return null;
    points.removeAt(i);
    if (!valid(drawing.kind, points, closed: drawing.polyClosed,
        arrows: drawing.pathArrows)) return null;
    return drawing.copyWith(
        first: points[0], last: points[1],
        extraPathAnchors: points.skip(2).toList(growable: false));
  }

  /// Reverse the authored sequence; arrow flags keep their start/end meaning.
  static PineWitnessTrend? reversed(PineWitnessTrend drawing) {
    if (!drawing.kind.isChain || drawing.positionLocked) return null;
    final original = anchors(drawing);
    final points = original.reversed.toList(growable: false);
    if (!valid(drawing.kind, points,
        closed: drawing.polyClosed, arrows: drawing.pathArrows)) return null;
    if (Iterable<int>.generate(points.length).every((i) => original[i] == points[i])) {
      return null;
    }
    return drawing.copyWith(
      first: points[0],
      last: points[1],
      extraPathAnchors: points.skip(2).toList(growable: false),
    );
  }

  static PinePolylineGeometry? project(
      PineWitnessTrend drawing,
      List<int> times,
      ChartViewport viewport,
      ChartPriceScale scale,
      Size plot) {
    final raw = anchors(drawing);
    if (!valid(drawing.kind, raw,
        closed: drawing.polyClosed, arrows: drawing.pathArrows)) return null;
    final vertices = <Offset>[];
    for (final anchor in raw) {
      final point =
          PineWitnessTrend.project(anchor, times, viewport, scale, plot);
      if (point == null) return null;
      vertices.add(point);
    }
    return PinePolylineGeometry(
        List.unmodifiable(vertices), drawing.polyClosed, drawing.pathArrows);
  }

  Iterable<(Offset, Offset)> get segments sync* {
    for (var i = 1; i < vertices.length; i++) {
      yield (vertices[i - 1], vertices[i]);
    }
    if (closed) yield (vertices.last, vertices.first);
  }

  Iterable<(Offset, Offset)> tips(double strokeWidth) sync* {
    if ((arrows & startArrow) != 0) {
      yield* pineArrowWings(vertices[1], vertices.first, strokeWidth);
    }
    if ((arrows & endArrow) != 0) {
      yield* pineArrowWings(
          vertices[vertices.length - 2], vertices.last, strokeWidth);
    }
  }

  Path get fillPath => Path()
    ..fillType = PathFillType.evenOdd
    ..addPolygon(vertices, closed);

  bool visible(Size plot, {required double width, required bool fill}) {
    bool visibleEdge((Offset, Offset) edge) =>
        PineWitnessDrawingProjection.hasVisibleExtent(edge.$1, edge.$2, plot);
    return segments.any(visibleEdge) ||
        tips(width).any(visibleEdge) ||
        (closed &&
            fill &&
            fillPath.contains(Offset(plot.width / 2, plot.height / 2)));
  }

  bool hit(Offset at, {required double width, required bool fill}) {
    bool close((Offset, Offset) edge) =>
        PineWitnessTrend.distanceToSegment(at, edge.$1, edge.$2) <= 7;
    return segments.any(close) ||
        tips(width).any(close) ||
        (closed && fill && fillPath.contains(at));
  }
}
