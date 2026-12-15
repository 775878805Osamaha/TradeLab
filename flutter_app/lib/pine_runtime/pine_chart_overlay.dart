import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pine_chart_adapter.dart';

/// Manual opt-in preview layer. It cannot catch chart gestures and does not
/// change the production viewport, price scale, drawings or persistent state.
/// This is deliberately not a TradingView renderer: Pine styles not accounted
/// for here remain available in the raw source map for diagnostics.
final class PineChartOverlay extends StatelessWidget {
  const PineChartOverlay({
    super.key,
    required this.frame,
    this.labelFontFamily,
    this.showSingleConfirmedSample = false,
  });

  final PineChartFrame frame;
  final String? labelFontFamily;
  final bool showSingleConfirmedSample;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _PineChartPainter(
            frame,
            labelFontFamily,
            showSingleConfirmedSample,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

final class _PineChartPainter extends CustomPainter {
  const _PineChartPainter(
    this.frame,
    this.labelFontFamily,
    this.showSingleConfirmedSample,
  );

  final PineChartFrame frame;
  final String? labelFontFamily;
  final bool showSingleConfirmedSample;

  @override
  bool shouldRepaint(covariant _PineChartPainter oldDelegate) =>
      !identical(frame, oldDelegate.frame) ||
      labelFontFamily != oldDelegate.labelFontFamily ||
      showSingleConfirmedSample != oldDelegate.showSingleConfirmedSample;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final previous = <(String, int), PineChartPlot>{};
    // Superseded unconfirmed updates must not be drawn on the same bar.
    final latest = <(int, String, int), PineChartPlot>{
      for (final plot in frame.plots)
        (plot.displayBarIndex, plot.title, plot.ordinal): plot,
    };
    for (final point in latest.values) {
      final key = (point.title, point.ordinal);
      final prior = previous[key];
      final y0 = prior?.y;
      final y1 = point.y;
      if (prior != null &&
          prior.displayBarIndex + 1 == point.displayBarIndex &&
          y0 != null &&
          y1 != null) {
        _stroke(
          canvas,
          Offset(prior.x, y0),
          Offset(point.x, y1),
          point.argb,
          1,
          'line.style_solid',
        );
      }
      if (showSingleConfirmedSample &&
          prior == null &&
          point.confirmed &&
          y1 != null &&
          point.argb != null) {
        final sample = Offset(point.x, y1);
        if (_bounded(sample)) {
          canvas.drawCircle(sample, 2, Paint()..color = Color(point.argb!));
        }
      }
      previous[key] = point;
    }
    for (final drawing in frame.drawings) {
      final a = Offset(drawing.x1, drawing.y1);
      final v = drawing.source;
      switch (drawing.kind) {
        case PineChartDrawingKind.line:
          _stroke(
            canvas,
            a,
            Offset(drawing.x2!, drawing.y2!),
            pinePreviewArgb(v['color']),
            v['width'] as int,
            v['style'],
          );
        case PineChartDrawingKind.box:
          final b = Offset(drawing.x2!, drawing.y2!);
          if (!_bounded(a) || !_bounded(b)) continue;
          final r = Rect.fromPoints(a, b);
          final background = pinePreviewArgb(v['bgcolor']);
          if (background != null) {
            canvas.drawRect(r, Paint()..color = Color(background));
          }
          final border = pinePreviewArgb(v['border_color']);
          final edges = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
          for (var i = 0; i < edges.length; i++) {
            _stroke(
              canvas,
              edges[i],
              edges[(i + 1) % edges.length],
              border,
              v['border_width'] as int,
              v['border_style'],
            );
          }
          _text(
            canvas,
            r.center,
            v['text'],
            pinePreviewArgb(v['text_color']),
            v['text_size'],
            label: false,
          );
        case PineChartDrawingKind.label:
          if (!_bounded(a)) continue;
          _text(
            canvas,
            a,
            v['text'],
            pinePreviewArgb(v['textcolor']),
            v['size'],
            label: true,
            background: v['style'] == 'label.style_none'
                ? null
                : pinePreviewArgb(v['color']),
          );
      }
    }
    for (final fill in frame.fills) {
      final a = Offset(fill.x, fill.y);
      if (!_bounded(a)) continue;
      final color = fill.side == 'buy'
          ? const Color(0xff00897b)
          : const Color(0xffe53935);
      final tip = fill.side == 'buy' ? -5.0 : 5.0;
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy + tip)
          ..lineTo(a.dx - 4, a.dy - tip)
          ..lineTo(a.dx + 4, a.dy - tip)
          ..close(),
        Paint()..color = color,
      );
    }
    canvas.restore();
  }

  static bool _bounded(Offset p) =>
      p.isFinite && p.dx.abs() < 1000000 && p.dy.abs() < 1000000;

  static void _stroke(
    Canvas c,
    Offset a,
    Offset b,
    int? color,
    int width,
    Object? style,
  ) {
    if (color == null || width <= 0 || !_bounded(a) || !_bounded(b)) return;
    final paint = Paint()
      ..color = Color(color)
      ..strokeWidth = width.toDouble();
    final dash = switch (style) {
      'line.style_dashed' => 6.0,
      'line.style_dotted' => 2.0,
      _ => null,
    };
    final distance = (b - a).distance;
    if (dash == null || distance == 0 || distance > 16000) {
      c.drawLine(a, b, paint);
      return;
    }
    final direction = (b - a) / distance;
    for (var i = 0.0; i < distance; i += dash + 4) {
      c.drawLine(
        a + direction * i,
        a + direction * math.min(distance, i + dash),
        paint,
      );
    }
  }

  void _text(
    Canvas canvas,
    Offset a,
    Object? raw,
    int? color,
    Object? rawSize, {
    required bool label,
    int? background,
  }) {
    if (raw is! String || raw.isEmpty || color == null) return;
    final size = switch (rawSize) {
      int pixels => pixels.clamp(1, 36).toDouble(),
      'size.tiny' => 8.0,
      'size.small' => 10.0,
      'size.large' => 14.0,
      'size.huge' => 18.0,
      _ => 12.0,
    };
    final text = TextPainter(
      text: TextSpan(
        text: raw,
        style: TextStyle(
          color: Color(color),
          fontFamily: labelFontFamily,
          fontSize: size,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: 240);
    final origin = a - Offset(text.width / 2, text.height / 2);
    if (label && background != null) {
      final bounds = (origin & text.size).inflate(2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(bounds, const Radius.circular(2)),
        Paint()..color = Color(background),
      );
    }
    text.paint(canvas, origin);
    text.dispose();
  }
}
