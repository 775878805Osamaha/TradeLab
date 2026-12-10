import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../chart/chart_viewport.dart';
import '../data/tradelab_data.dart';

typedef PineViewportPlot = Widget Function(
  ChartViewport viewport,
  ChartPriceScale scale,
  Size plotSize,
);

enum _GestureKind { plot, price, time, gutter }

/// Opt-in workspace-only navigation. No market data is mutated or requested.
/// All children, gestures, and the rulers receive the same plot dimensions.
final class PineViewportGesturePane extends StatefulWidget {
  const PineViewportGesturePane({
    super.key,
    required this.candles,
    required this.plot,
    this.revealedOpenUtcMs = const [],
    this.initialViewport = const ChartViewport(rightMarginBars: 2),
  });

  final List<TradeCandle> candles;
  final PineViewportPlot plot;

  /// Timestamps from the already revealed candle prefix, never an external clock.
  final List<int> revealedOpenUtcMs;
  final ChartViewport initialViewport;
  static const priceWidth = 64.0;
  static const timeHeight = 22.0;

  @override
  State<PineViewportGesturePane> createState() =>
      _PineViewportGesturePaneState();
}

final class _PineViewportGesturePaneState
    extends State<PineViewportGesturePane> {
  late ChartViewport _viewport = widget.initialViewport;
  ChartPriceScale? _manualPrice;
  ChartTouchGesture? _plotGesture;
  _GestureKind? _kind;
  Offset? _lastPointer;
  Offset? _axisAnchor;
  late List<int> _axisTimes = PineWitnessTimeAxis.validated(
    widget.revealedOpenUtcMs,
    widget.candles.length,
  );
  int? _inspectionIndex;
  double? _inspectionPrice;

  @override
  void didUpdateWidget(covariant PineViewportGesturePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.revealedOpenUtcMs, widget.revealedOpenUtcMs) ||
        oldWidget.candles.length != widget.candles.length) {
      _axisTimes = PineWitnessTimeAxis.validated(
        widget.revealedOpenUtcMs,
        widget.candles.length,
      );
      _reset();
    }
    // A newly revealed prefix is a different navigation surface. Avoid
    // keeping a selection/gesture on a bar that has disappeared in Replay.
    if (!identical(widget.candles, oldWidget.candles)) {
      final older = oldWidget.candles;
      final current = widget.candles;
      var same = current.length == older.length;
      for (var i = 0; same && i < current.length; i++) {
        same = identical(current[i], older[i]);
      }
      if (!same) _reset();
    }
  }

  void _reset() {
    _viewport = widget.initialViewport;
    _manualPrice = null;
    _inspectionIndex = null;
    _inspectionPrice = null;
    _endGesture();
  }

  void _endGesture() {
    _kind = null;
    _plotGesture = null;
    _lastPointer = null;
    _axisAnchor = null;
  }

  void _inspect(Offset point, Size plotSize, ChartPriceScale scale) {
    if (!(Offset.zero & plotSize).contains(point)) return;
    final pick = ChartCrosshairSnap.resolve(
      viewport: _viewport,
      touchX: point.dx,
      plotWidth: plotSize.width,
      candleCount: widget.candles.length,
    );
    _inspectionIndex = pick.index;
    _inspectionPrice = pick.index != null ? scale.price(point.dy) : null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final plotSize = Size(
        box.maxWidth - PineViewportGesturePane.priceWidth,
        box.maxHeight - PineViewportGesturePane.timeHeight,
      );
      if (!plotSize.isFinite ||
          plotSize.width < 16 ||
          plotSize.height < 16 ||
          widget.candles.isEmpty)
        return const SizedBox.shrink();
      final count = widget.candles.length;
      final scale =
          _manualPrice?.withHeight(plotSize.height) ??
          ChartPriceScale.visible(
            widget.candles,
            _viewport,
            plotSize.width,
            plotSize.height,
          );
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: () => setState(_reset),
        onTapUp: (details) =>
            setState(() => _inspect(details.localPosition, plotSize, scale)),
        onScaleStart: (details) {
          final p = details.localFocalPoint;
          _kind = p.dy >= plotSize.height
              ? (p.dx >= plotSize.width
                    ? _GestureKind.gutter
                    : _GestureKind.time)
              : (p.dx >= plotSize.width
                    ? _GestureKind.price
                    : _GestureKind.plot);
          _lastPointer = p;
          _axisAnchor = p;
          _plotGesture = ChartTouchGesture();
        },
        onScaleUpdate: (details) {
          final kind = _kind;
          if (kind == null || kind == _GestureKind.gutter) return;
          final p = details.localFocalPoint;
          if (!p.isFinite) {
            _lastPointer = null;
            return;
          }
          final previous = _lastPointer;
          _lastPointer = p;
          if (kind == _GestureKind.plot) {
            setState(
              () => _viewport = _plotGesture!.update(
                viewport: _viewport,
                pointerCount: details.pointerCount,
                focalX: p.dx,
                scale: details.scale,
                deltaX: p.dx - (previous?.dx ?? p.dx),
                plotWidth: plotSize.width,
                candleCount: count,
              ),
            );
          } else if (details.pointerCount == 1 &&
              previous != null &&
              _axisAnchor != null) {
            // A change in pointer count ends ruler gestures; a recentered
            // centroid is not a user's ruler drag.
            if (kind == _GestureKind.price) {
              setState(
                () => _manualPrice = (_manualPrice ?? scale)
                    .withHeight(plotSize.height)
                    .dragPriceAxis(
                      deltaY: p.dy - previous.dy,
                      focalY: _axisAnchor!.dy,
                    ),
              );
            } else {
              setState(
                () => _viewport = _viewport.dragTimeAxis(
                  deltaX: p.dx - previous.dx,
                  anchorX: _axisAnchor!.dx,
                  plotWidth: plotSize.width,
                  candleCount: count,
                ),
              );
            }
          } else if (details.pointerCount != 1) {
            _endGesture();
          }
        },
        onScaleEnd: (_) => _endGesture(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              top: 0,
              width: plotSize.width,
              height: plotSize.height,
              child: ClipRect(child: widget.plot(_viewport, scale, plotSize)),
            ),
            IgnorePointer(
              child: CustomPaint(
                painter: _Rulers(
                  plotSize,
                  _viewport,
                  scale,
                  count,
                  Theme.of(context).colorScheme,
                  _inspectionIndex,
                  _inspectionPrice,
                  _axisTimes,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Narrow UTC labels for this isolated preview. Exchange calendar labels and
/// TradingView axes remain separate acceptance gates.
abstract final class PineWitnessTimeAxis {
  static List<int> validated(List<int> times, int candleCount) {
    if (times.length != candleCount || times.isEmpty) return const [];
    var previous = -1;
    for (final value in times) {
      // Reject malformed/out-of-order/unsupported dates, not silently resample.
      if (value <= previous || value > 253402300799999) return const [];
      previous = value;
    }
    return List<int>.unmodifiable(times);
  }

  static String label(List<int> validatedTimes, int index) {
    if (index < 0 || index >= validatedTimes.length) return '#$index';
    final d = DateTime.fromMillisecondsSinceEpoch(
      validatedTimes[index],
      isUtc: true,
    );
    String two(int n) => n.toString().padLeft(2, '0');
    if (d.hour == 0 && d.minute == 0) return '${two(d.month)}/${two(d.day)}';
    return '${two(d.hour)}:${two(d.minute)}';
  }
}

final class _Rulers extends CustomPainter {
  const _Rulers(
    this.plot,
    this.viewport,
    this.scale,
    this.count,
    this.colors,
    this.inspectionIndex,
    this.inspectionPrice,
    this.axisTimes,
  );
  final Size plot;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  final int count;
  final ColorScheme colors;
  final int? inspectionIndex;
  final double? inspectionPrice;
  final List<int> axisTimes;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = colors.surfaceContainer;
    final line = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1;
    canvas.drawRect(
      Rect.fromLTRB(plot.width, 0, size.width, plot.height),
      fill,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, plot.height, size.width, size.height),
      fill,
    );
    canvas.drawLine(
      Offset(plot.width, 0),
      Offset(plot.width, plot.height),
      line,
    );
    canvas.drawLine(
      Offset(0, plot.height),
      Offset(plot.width, plot.height),
      line,
    );
    void label(String text, Offset p, double maxWidth) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(color: colors.onSurface, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);
      painter.paint(canvas, p);
      painter.dispose();
    }

    for (var i = 1; i <= 3; i++) {
      final y = plot.height * i / 4;
      label(
        scale.axisLabel(scale.price(y), 2),
        Offset(plot.width + 4, y - 6),
        PineViewportGesturePane.priceWidth - 6,
      );
      final x = plot.width * i / 4;
      final index = viewport.indexAt(
        x: x,
        plotWidth: plot.width,
        candleCount: count,
      );
      if (index != null) {
        label(
          PineWitnessTimeAxis.label(axisTimes, index),
          Offset(x - 14, plot.height + 4),
          38,
        );
      }
    }
    if (axisTimes.isNotEmpty) {
      label(
        'UTC',
        Offset(plot.width + 4, plot.height + 4),
        PineViewportGesturePane.priceWidth - 6,
      );
    }
    final ix = inspectionIndex;
    final price = inspectionPrice;
    if (ix == null || price == null || ix >= count) return;
    final x = viewport.chartX(
      index: ix,
      candleCount: count,
      plotWidth: plot.width,
    );
    final y = scale.y(price);
    if (!(Offset.zero & plot).contains(Offset(x, y))) return;
    final focus = Paint()
      ..color = colors.primary
      ..strokeWidth = 1;
    canvas.drawLine(Offset(x, 0), Offset(x, plot.height), focus);
    canvas.drawLine(Offset(0, y), Offset(plot.width, y), focus);
  }

  @override
  bool shouldRepaint(covariant _Rulers old) =>
      plot != old.plot ||
      viewport != old.viewport ||
      scale != old.scale ||
      count != old.count ||
      colors != old.colors ||
      !identical(axisTimes, old.axisTimes) ||
      inspectionIndex != old.inspectionIndex ||
      inspectionPrice != old.inspectionPrice;
}
