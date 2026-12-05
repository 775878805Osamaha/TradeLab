import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'chart_type_sheet.dart';
import 'chart_viewport.dart';
import 'chart_symbol_settings.dart';

/// Pure rendering; every point is a candle already present in the caller's
/// confirmed series. No request, timestamp synthesis or source mutation.
abstract final class ChartSeriesRenderer {
  static bool handles(ChartKind kind) => const [
    ChartKind.bars, ChartKind.hollowCandles, ChartKind.line,
    ChartKind.markedLine, ChartKind.steppedLine, ChartKind.area,
    ChartKind.hlcArea, ChartKind.highLow,
  ].contains(kind);

  static void paint(Canvas canvas, ChartKind kind, List<TradeCandle> candles,
      ChartViewport viewport, ChartPriceScale scale, ChartSymbolSettings settings,
      double width, int start, int end) {
    if (!handles(kind) || start >= end || candles.isEmpty) return;
    final y = scale.prepareYForFrame();
    double x(int i) => viewport.chartX(index: i, candleCount: candles.length,
      plotWidth: width);
    final half = viewport.barWidth * .34;
    if (kind == ChartKind.bars || kind == ChartKind.highLow ||
        kind == ChartKind.hollowCandles) {
      final bull = Paint()..color = Color(settings.bodyBull);
      final bear = Paint()..color = Color(settings.bodyBear);
      final bullStroke = Paint()..color = Color(settings.borderBull)
        ..style = PaintingStyle.stroke..strokeWidth = 1;
      final bearStroke = Paint()..color = Color(settings.borderBear)
        ..style = PaintingStyle.stroke..strokeWidth = 1;
      for (var i = start; i < end; i++) {
        final c = candles[i], cx = x(i);
        final rise = settings.colorByPreviousClose && i > 0
          ? c.close >= candles[i - 1].close : c.positive;
        final high = y(c.high), low = y(c.low), open = y(c.open), close = y(c.close);
        final color = rise ? bull : bear;
        final outline = rise ? bullStroke : bearStroke;
        final wick = Paint()..color = Color(rise ? settings.wickBull : settings.wickBear)
          ..strokeWidth = 1;
        if (kind == ChartKind.bars) {
          canvas.drawLine(Offset(cx, high), Offset(cx, low), color..strokeWidth = 1);
          canvas.drawLine(Offset(cx - half, open), Offset(cx, open), color);
          canvas.drawLine(Offset(cx, close), Offset(cx + half, close), color);
        } else if (kind == ChartKind.highLow) {
          final rect = Rect.fromLTRB(cx - half, math.min(high, low),
            cx + half, math.max(high, low));
          canvas.drawRect(rect, outline);
        } else {
          final top = math.min(open, close);
          final bottom = math.max(top + 1, math.max(open, close));
          if (settings.wickVisible) {
            final wickTop = math.min(high, low), wickBottom = math.max(high, low);
            canvas.drawLine(Offset(cx, wickTop), Offset(cx, top), wick);
            canvas.drawLine(Offset(cx, bottom), Offset(cx, wickBottom), wick);
          }
          final rect = Rect.fromLTRB(cx - half, top, cx + half, bottom);
          if (settings.bodyVisible && !c.positive) canvas.drawRect(rect, color);
          if (settings.borderVisible || settings.bodyVisible && c.positive) {
            canvas.drawRect(rect, outline);
          }
        }
      }
      return;
    }
    Path trace(double Function(TradeCandle) value, {bool stepped = false}) {
      final path = Path()..moveTo(x(start), y(value(candles[start])));
      for (var i = start + 1; i < end; i++) {
        if (stepped) path.lineTo(x(i), y(value(candles[i - 1])));
        path.lineTo(x(i), y(value(candles[i])));
      }
      return path;
    }
    double close(TradeCandle c) => c.close;
    double high(TradeCandle c) => c.high;
    double low(TradeCandle c) => c.low;
    final main = trace(close, stepped: kind == ChartKind.steppedLine);
    final stroke = Paint()..color = const Color(0xFF2962FF)
      ..strokeWidth = 1.7..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    if (kind == ChartKind.area) {
      final fill = Path.from(main)..lineTo(x(end - 1), scale.height)
        ..lineTo(x(start), scale.height)..close();
      canvas.drawPath(fill, Paint()..shader = const LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0x552962FF), Color(0x032962FF)],
      ).createShader(Rect.fromLTWH(0, 0, width, scale.height)));
    } else if (kind == ChartKind.hlcArea) {
      final fill = trace(high);
      for (var i = end - 1; i >= start; i--) {
        fill.lineTo(x(i), y(low(candles[i])));
      }
      fill.close();
      canvas.drawPath(fill, Paint()..color = const Color(0x252962FF));
      final envelope = Paint()..color = const Color(0xFF829EFF)
        ..strokeWidth = .9..style = PaintingStyle.stroke;
      canvas.drawPath(trace(high), envelope);
      canvas.drawPath(trace(low), envelope);
    }
    canvas.drawPath(main, stroke);
    if (kind == ChartKind.markedLine || end - start == 1) {
      final point = Paint()..color = const Color(0xFF2962FF);
      final radius = math.min(2.5, viewport.barWidth * .26);
      for (var i = start; i < end; i++) {
        canvas.drawCircle(Offset(x(i), y(candles[i].close)), radius, point);
      }
    }
  }
}
