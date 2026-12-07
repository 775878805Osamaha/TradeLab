import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tradelab_theme.dart';
import 'chart_crosshair_time_label.dart';
import 'chart_panel_settings.dart';
import 'chart_scale_settings.dart';
import 'chart_source_time_grid.dart';
import 'chart_symbol_settings.dart';
import 'chart_time_gap.dart';
import 'chart_time_axis_label_layout.dart';
import 'chart_viewport.dart';

/// A single time ruler shared by the price pane and every study pane.
class ChartTimeRulerPainter extends CustomPainter {
  const ChartTimeRulerPainter({
    required this.viewport, required this.candleCount, required this.timestamps,
    required this.timeframe, required this.rangeMode, required this.panel,
    required this.scaleSettings, required this.symbolSettings,
    required this.dark, this.crosshairX, this.rectangleEndIndex,
    this.rectangleCenterIndex,
  });

  static const double height = 24;
  static const double axisWidth = 61;
  final ChartViewport viewport;
  final int candleCount;
  final List<int> timestamps;
  final String timeframe;
  final bool rangeMode, dark;
  final ChartPanelSettings panel;
  final ChartScaleSettings scaleSettings;
  final ChartSymbolSettings symbolSettings;
  final double? crosshairX;
  final int? rectangleEndIndex;
  final double? rectangleCenterIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Color(panel.resolvedBackground(dark));
    final ink = Color(panel.resolvedAxisInk(dark));
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final axis = size.width - axisWidth;
    if (axis <= 30 || candleCount == 0 || size.height < height) return;
    final layout = ChartTimeAxisLabelLayout(plotWidth: axis, leftInset: 0);
    final validTimes = timestamps.length >= candleCount;
    TextPainter? badge;
    double badgeLeft = 0, badgeWidth = 0;
    var badgeColor = TradeColors.blue;

    void prepareBadge(int index, double center, Color color) {
      if (!validTimes || index < 0 || index >= candleCount ||
          timestamps[index] <= 0 || !center.isFinite) return;
      final text = ChartCrosshairTimeLabel.fromSource(
        utcTimestampMs: timestamps[index], zone: symbolSettings.timeZone,
        rangeMode: rangeMode);
      badge = TextPainter(text: TextSpan(text: text,
        style: const TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], color: Colors.white, fontSize: 9)),
        textDirection: TextDirection.ltr, maxLines: 1)..layout();
      badgeWidth = ChartCrosshairTimeLabel.badgeWidth(
        measuredTextWidth: badge!.width, plotWidth: axis);
      badgeLeft = (center - badgeWidth / 2)
        .clamp(0.0, math.max(0.0, axis - badgeWidth)).toDouble();
      badgeColor = color;
      layout.reserve(left: badgeLeft, right: badgeLeft + badgeWidth);
    }

    final x = crosshairX;
    if (x != null && x.isFinite) {
      final selected = ChartCrosshairSnap.resolve(viewport: viewport,
        touchX: x, plotWidth: axis, candleCount: candleCount);
      if (selected.index != null) {
        prepareBadge(selected.index!, selected.x, TradeColors.blue);
      }
    } else if (rectangleEndIndex != null && rectangleCenterIndex != null) {
      // Use the selected rectangle's authentic end-bar timestamp.
      final center = rectangleCenterIndex!;
      final low = center.floor();
      final left = viewport.chartX(index: low, candleCount: candleCount,
        plotWidth: axis);
      final projected = left + (center - low) * viewport.barWidth;
      prepareBadge(rectangleEndIndex!, projected, TradeColors.rectangleAxisTag);
    }

    if (validTimes) {
      final labels = <({double x, TextPainter painter, bool major})>[];
      for (final mark in ChartSourceTimeGrid.verified(viewport: viewport,
          plotWidth: axis, candleCount: candleCount, timestamps: timestamps)) {
        final local = symbolSettings.timeZone.displayDate(timestamps[mark.index]);
        final boundary = ChartSourceTimeGrid.beginsDisplayedDay(
          sourceIndex: mark.index, barWidth: viewport.barWidth,
          timestampsUtcMs: timestamps, zone: symbolSettings.timeZone);
        final weekday = ChartSourceTimeGrid.usesWeekdayLabel(
          timeframe: timeframe, rangeMode: rangeMode, dayBoundary: boundary,
          weekdayOnLabels: scaleSettings.weekdayOnLabels);
        final label = ChartSourceTimeGrid.labelForDate(displayed: local,
          timeframe: timeframe, rangeMode: rangeMode, dayBoundary: boundary);
        final painter = TextPainter(
          text: TextSpan(text: weekday
              ? ChartScaleSettings.weekdays[local.weekday - 1] : label.text,
            style: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], color: ink,
              fontSize: math.max(9, panel.axisTextSize - 2).toDouble(),
              fontWeight: weekday || label.major ? FontWeight.w800 : FontWeight.w500)),
          textDirection: weekday ? TextDirection.rtl : TextDirection.ltr,
          maxLines: 1,
        )..layout();
        labels.add((x: mark.x, painter: painter, major: weekday || label.major));
      }
      final accepted = layout.reservePrioritized([
        for (final label in labels)
          (centerX: label.x, width: label.painter.width, major: label.major),
      ]);
      for (final index in accepted) {
        final label = labels[index];
        label.painter.paint(canvas, Offset(label.x - label.painter.width / 2, 4));
      }
      for (final label in labels) {
        label.painter.dispose();
      }
      final (first, end) = viewport.visibleIndices(
        plotWidth: axis, candleCount: candleCount, overdraw: 0);
      if (first < end && timestamps[end - 1] > 0) {
        final zone = symbolSettings.timeZone;
        final instant = DateTime.fromMillisecondsSinceEpoch(
          timestamps[end - 1], isUtc: true);
        final offset = zone == ChartTimeZone.newYork
            ? ChartTimeZone.newYorkOffset(instant)
            : zone == ChartTimeZone.device
                ? instant.toLocal().timeZoneOffset : Duration.zero;
        final minutes = offset.inMinutes;
        final hours = minutes.abs() ~/ 60;
        final remainder = minutes.abs() % 60;
        final suffix = remainder == 0 ? '' : ':${remainder.toString().padLeft(2, '0')}';
        final label = minutes == 0 ? 'UTC' :
            'UTC${minutes < 0 ? '-' : '+'}$hours$suffix';
        final painter = TextPainter(text: TextSpan(text: label,
          style: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: ['Noto Sans Arabic'], color: ink, fontSize: 9)),
          textDirection: TextDirection.ltr, maxLines: 1)..layout();
        painter.paint(canvas, Offset(axis + 3, 4));
        painter.dispose();
      }
    }
    if (crosshairX == null) {
      final paint = Paint()
        ..color = ink.withValues(alpha: .6)
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round;
      for (final gap in ChartTimeGap.visible(timestamps: timestamps,
          viewport: viewport, width: axis, candleCount: candleCount,
          timeframe: timeframe, rangeMode: rangeMode)) {
        // Two unobtrusive marks below the labels; no additional chart row.
        for (final dx in [-2.0, 2.0]) {
          canvas.drawLine(Offset(gap.x + dx - 1, size.height - 1),
            Offset(gap.x + dx + 1, size.height - 6), paint);
        }
      }
    }
    final selectedBadge = badge;
    if (selectedBadge != null) {
      final bounds = Rect.fromLTWH(badgeLeft, 0, badgeWidth, 20);
      canvas.drawRect(bounds, Paint()..color = badgeColor);
      canvas.save();
      canvas.clipRect(bounds);
      selectedBadge.paint(canvas, Offset(badgeLeft + 5, 4));
      canvas.restore();
      selectedBadge.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant ChartTimeRulerPainter old) =>
    old.viewport != viewport || old.candleCount != candleCount ||
    !identical(old.timestamps, timestamps) || old.timeframe != timeframe ||
    old.rangeMode != rangeMode || old.panel != panel ||
    old.scaleSettings != scaleSettings || old.symbolSettings != symbolSettings ||
    old.dark != dark || old.crosshairX != crosshairX ||
    old.rectangleEndIndex != rectangleEndIndex ||
    old.rectangleCenterIndex != rectangleCenterIndex;
}
