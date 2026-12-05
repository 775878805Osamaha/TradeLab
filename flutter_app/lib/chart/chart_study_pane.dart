import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'chart_study_engine.dart';
import 'chart_viewport.dart';
import 'chart_source_time_grid.dart';
import 'chart_panel_settings.dart';
import 'chart_price_label_layout.dart';
import 'chart_study_visual_style.dart';

/// Independent study scale, based strictly on visible candle cells.
class ChartStudyDomain {
  const ChartStudyDomain(this.minimum, this.maximum);
  final double minimum;
  final double maximum;

  static ChartStudyDomain visible(ChartStudy study,
      List<ChartStudyLine> lines, ChartViewport viewport,
      double width, int count) {
    if (study == ChartStudy.rsi || study == ChartStudy.dmi || study == ChartStudy.stochastic) {
      return const ChartStudyDomain(0, 100);
    }
    if (study == ChartStudy.williamsR) return const ChartStudyDomain(-100, 0);
    final (start, end) = viewport.visibleIndices(
      plotWidth: width, candleCount: count, overdraw: 0);
    final zeroBased = study == ChartStudy.macd || study == ChartStudy.roc || study == ChartStudy.cci ||
      study == ChartStudy.momentum || study == ChartStudy.awesomeOscillator;
    var low = zeroBased ? 0.0 : double.infinity;
    var high = zeroBased ? 0.0 : double.negativeInfinity;
    for (final line in lines) {
      for (var i = start; i < end && i < line.values.length; i++) {
        final v = line.values[i];
        if (v == null || !v.isFinite) continue;
        low = math.min(low, v);
        high = math.max(high, v);
      }
    }
    if (study == ChartStudy.choppiness) {
      low = math.min(low, 0); high = math.max(high, 100);
    }
    if (!low.isFinite || !high.isFinite) return const ChartStudyDomain(0, 1);
    final padding = math.max((high - low) * .08, math.max(high.abs() * .00001, .000001));
    return ChartStudyDomain(low - padding, high + padding);
  }

  double y(double value, double top, double height) =>
      top + (maximum - value) / (maximum - minimum) * height;
}

class ChartStudyPane extends StatelessWidget {
  const ChartStudyPane({super.key, required this.study, required this.lines,
    required this.viewport, required this.candleCount, this.parameters,
    this.crosshairX, this.panel});
  final ChartStudy study;
  final List<ChartStudyLine> lines;
  final ChartViewport viewport;
  final int candleCount;
  final ChartStudyParameters? parameters;
  final double? crosshairX;
  final ChartPanelSettings? panel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RepaintBoundary(child: CustomPaint(
      key: const Key('chart-native-study-paint'),
      size: Size.infinite,
      painter: _StudyPainter(study, lines, viewport, candleCount,
        colors.surface, colors.onSurface, colors.outlineVariant,
        study.titleFor(parameters ?? study.defaults), crosshairX, panel),
    ));
  }
}

class _StudyPainter extends CustomPainter {
  _StudyPainter(this.study, this.lines, this.viewport, this.count,
    this.background, this.foreground, this.border, this.title,
    this.crosshairX, this.panel);
  final ChartStudy study;
  final List<ChartStudyLine> lines;
  final ChartViewport viewport;
  final int count;
  final Color background, foreground, border;
  final String title;
  final double? crosshairX;
  final ChartPanelSettings? panel;

  @override
  void paint(Canvas canvas, Size size) {
    final preferences = panel;
    final fill = preferences == null || preferences.backgroundColor == 0xFFFFFFFF
        ? background : Color(preferences.backgroundColor);
    canvas.drawRect(Offset.zero & size, Paint()..color = fill);
    final width = size.width - 61;
    if (width <= 30 || size.height <= 30 || count == 0) return;
    const top = 18.0;
    final height = size.height - top - 3;
    final domain = ChartStudyDomain.visible(study, lines, viewport, width, count);
    double y(double value) => domain.y(value, top, height);
    final grid = Paint()..color = border..strokeWidth = .6;
    canvas.drawLine(Offset.zero, Offset(size.width, 0), grid);
    canvas.drawLine(Offset(width, 0), Offset(width, size.height), grid);
    if (preferences != null && preferences.verticalGridVisible) {
      for (final mark in ChartSourceTimeGrid.visible(viewport: viewport,
          plotWidth: width, candleCount: count)) {
        _vertical(canvas, mark.x, 0, size.height,
          Color(preferences.verticalGridColor), preferences.verticalGridStroke);
      }
    }
    final ticks = study == ChartStudy.rsi ? <double>[30, 50, 70]
      : study == ChartStudy.stochastic ? <double>[20, 50, 80]
      : study == ChartStudy.williamsR ? <double>[-80, -50, -20]
      : study == ChartStudy.choppiness ? <double>[38.2, 50, 61.8]
      : study == ChartStudy.dmi ? <double>[25, 50, 75]
      : <double>[domain.minimum, (domain.minimum + domain.maximum) / 2,
          domain.maximum];
    final cross = crosshairX;
    final snap = cross != null && cross.isFinite
      ? ChartCrosshairSnap.resolve(viewport: viewport,
          touchX: cross, plotWidth: width, candleCount: count)
      : null;
    final index = cross != null ? (snap?.index ?? -1) : count - 1;
    final reservations = ChartPriceLabelReservations(size.height);
    // Indicator value badges take precedence over ordinary axis ticks.
    final badges = <({double top, String text, Color color})>[];
    for (final line in lines) {
      if (index < 0 || index >= line.values.length) continue;
      final value = line.values[index];
      if (value == null || !value.isFinite ||
          value < domain.minimum || value > domain.maximum) continue;
      final at = reservations.reserve(y(value), 16);
      if (at == null) continue;
      badges.add((top: at, text: ChartStudyVisualStyle.valueText(value),
        color: Color(ChartStudyVisualStyle.lineColor(study, line, index))));
    }
    for (final tick in ticks) {
      final py = y(tick);
      if (preferences == null || preferences.horizontalGridVisible) {
        final paint = Paint()
          ..color = preferences == null ? border : Color(preferences.horizontalGridColor)
          ..strokeWidth = .6;
        if (preferences?.horizontalGridStroke == ChartGridStroke.dashed) {
          for (var x = 0.0; x < width; x += 8) {
            canvas.drawLine(Offset(x, py), Offset(math.min(x + 4, width), py), paint);
          }
        } else {
          canvas.drawLine(Offset(0, py), Offset(width, py), paint);
        }
      }
      final at = reservations.reserve(py, 12);
      if (at != null) {
        _label(canvas, ChartStudyVisualStyle.valueText(tick),
          Offset(width + 3, at), foreground, 9, 55);
      }
    }
    final (start, end) = viewport.visibleIndices(
      plotWidth: width, candleCount: count);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, top, width, height));
    // Histograms first, then overlay lines. All x values use candle centers.
    for (final line in lines.where((line) => line.histogram)) {
      final zero = y(0);
      final paint = Paint();
      for (var i = start; i < end && i < line.values.length; i++) {
        final value = line.values[i];
        if (value == null || !value.isFinite) continue;
        final x = viewport.chartX(index: i, candleCount: count, plotWidth: width);
        final py = y(value);
        paint.color = Color(ChartStudyVisualStyle.lineColor(study, line, i));
        canvas.drawRect(Rect.fromLTRB(x - viewport.barWidth * .32,
          math.min(zero, py), x + viewport.barWidth * .32,
          math.max(zero, py)), paint);
      }
    }
    for (final line in lines.where((line) => !line.histogram)) {
      final path = Path();
      var started = false;
      for (var i = start; i < end && i < line.values.length; i++) {
        final value = line.values[i];
        if (value == null || !value.isFinite) {
          started = false;
          continue;
        }
        final x = viewport.chartX(index: i, candleCount: count, plotWidth: width);
        if (started) {
          path.lineTo(x, y(value));
        } else {
          path.moveTo(x, y(value));
          started = true;
        }
      }
      canvas.drawPath(path, Paint()..color = Color(line.argb)
        ..strokeWidth = 1.25..style = PaintingStyle.stroke);
    }
    canvas.restore();
    if (snap != null) {
      _vertical(canvas, snap.x, 0, size.height,
        Color(preferences?.crosshairColor ?? 0xFF9E9E9E),
        preferences?.crosshairStroke ?? ChartGridStroke.dashed);
    }
    for (final badge in badges) {
      final rect = Rect.fromLTWH(width + 1, badge.top, 59, 16);
      canvas.drawRect(rect, Paint()..color = badge.color);
      final ink = badge.color.computeLuminance() > .45 ? Colors.black : Colors.white;
      _label(canvas, badge.text, Offset(width + 4, badge.top + 2), ink, 10, 54);
    }
    final spans = <TextSpan>[TextSpan(text: title, style: TextStyle(color: foreground))];
    for (final line in lines) {
      if (index < 0 || index >= line.values.length) continue;
      final v = line.values[index];
      if (v == null || !v.isFinite) continue;
      spans.add(TextSpan(text: '  ${line.name} ${ChartStudyVisualStyle.valueText(v)}',
        style: TextStyle(color: Color(ChartStudyVisualStyle.lineColor(study, line, index)))));
    }
    final legend = TextPainter(text: TextSpan(
      style: const TextStyle(fontFamily: 'Roboto', fontSize: 11), children: spans),
      textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')
      ..layout(maxWidth: width - 10);
    legend.paint(canvas, const Offset(5, 2));
    legend.dispose();
  }

  static void _vertical(Canvas canvas, double x, double top, double bottom,
      Color color, ChartGridStroke stroke) {
    final paint = Paint()..color = color..strokeWidth = .75;
    if (stroke == ChartGridStroke.solid) {
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
    } else {
      for (var y = top; y < bottom; y += 8) {
        canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 4, bottom)), paint);
      }
    }
  }

  static void _label(Canvas canvas, String label, Offset point,
      Color color, double fontSize, double width) {
    if (width <= 0) return;
    final painter = TextPainter(text: TextSpan(text: label,
      style: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], color: color, fontSize: fontSize)),
      maxLines: 1, ellipsis: '…', textDirection: TextDirection.ltr)
      ..layout(maxWidth: width);
    painter.paint(canvas, point);
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _StudyPainter old) =>
    old.study != study || old.title != title || !identical(old.lines, lines) ||
    old.viewport != viewport || old.count != count ||
    old.background != background || old.foreground != foreground ||
    old.border != border || old.crosshairX != crosshairX || old.panel != panel;
}
