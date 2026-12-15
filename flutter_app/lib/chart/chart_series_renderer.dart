import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/tradelab_data.dart';
import 'chart_type_sheet.dart';
import 'chart_viewport.dart';
import 'chart_symbol_settings.dart';

enum ChartPriceInput {
  close, open, high, low, hl2, hlc3, ohlc4;

  double read(TradeCandle candle) => switch (this) {
    close => candle.close,
    open => candle.open,
    high => candle.high,
    low => candle.low,
    hl2 => candle.high / 2 + candle.low / 2,
    hlc3 => candle.high / 3 + candle.low / 3 + candle.close / 3,
    ohlc4 => candle.open / 4 + candle.high / 4 + candle.low / 4 + candle.close / 4,
  };
}

/// Pure rendering; every point is a candle already present in the caller's
/// confirmed series. No request, timestamp synthesis or source mutation.
abstract final class ChartSeriesRenderer {
  static bool handles(ChartKind kind) => const [
    ChartKind.bars, ChartKind.hollowCandles, ChartKind.line,
    ChartKind.markedLine, ChartKind.steppedLine, ChartKind.area,
    ChartKind.hlcArea, ChartKind.highLow, ChartKind.baseline, ChartKind.columns,
  ].contains(kind);

  static bool allowsPriceInput(ChartKind kind) => const {
    ChartKind.line, ChartKind.markedLine, ChartKind.steppedLine,
    ChartKind.area, ChartKind.baseline, ChartKind.columns,
  }.contains(kind);

  static void paint(Canvas canvas, ChartKind kind, List<TradeCandle> candles,
      ChartViewport viewport, ChartPriceScale scale, ChartSymbolSettings settings,
      double width, int start, int end, {
      Color lineColor = const Color(0xFF2962FF),
      double baselineLevel = .5,
      ChartPriceInput priceInput = ChartPriceInput.close,
    }) {
    if (!handles(kind) || start >= end || candles.isEmpty) return;
    final y = scale.prepareYForFrame();
    double x(int i) => viewport.chartX(index: i, candleCount: candles.length,
      plotWidth: width);
    final half = viewport.barWidth * .34;
    if (kind == ChartKind.columns) {
      final zero = scale.usesLogarithmic ? double.infinity : y(0);
      final bottom = zero.isFinite
          ? zero.clamp(0.0, scale.height).toDouble()
          : (scale.inverted ? 0.0 : scale.height);
      final rising = Paint()..color = Color(settings.bodyBull);
      final falling = Paint()..color = Color(settings.bodyBear);
      for (var i = start; i < end; i++) {
        final value = priceInput.read(candles[i]);
        final top = y(value);
        if (!top.isFinite) continue;
        final cx = x(i);
        final up = i == 0 ? candles[i].positive : value >= priceInput.read(candles[i - 1]);
        canvas.drawRect(Rect.fromLTRB(cx-half, math.min(top,bottom),
          cx+half, math.max(top,bottom)), up ? rising : falling);
      }
      return;
    }
    if (kind == ChartKind.highLow) {
      // This style represents the full traded range in one hue, with no
      // directional signal derived from the body or previous close.
      final body = Paint()..color = lineColor.withValues(alpha: .32);
      final border = Paint()..color = lineColor
        ..style = PaintingStyle.stroke..strokeWidth = 1;
      for (var i = start; i < end; i++) {
        final candle = candles[i], cx = x(i);
        final high = y(candle.high), low = y(candle.low);
        final top = math.min(high, low);
        final box = Rect.fromLTRB(cx-half, top, cx+half,
            math.max(top + 1, math.max(high, low)));
        if (settings.bodyVisible) canvas.drawRect(box, body);
        if (settings.borderVisible) canvas.drawRect(box, border);
      }
      return;
    }
    if (kind == ChartKind.bars || kind == ChartKind.hollowCandles) {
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
    double value(TradeCandle c) => allowsPriceInput(kind) ? priceInput.read(c) : c.close;
    double high(TradeCandle c) => c.high;
    double low(TradeCandle c) => c.low;
    final main = trace(value, stepped: kind == ChartKind.steppedLine);
    final stroke = Paint()..color = lineColor
      ..strokeWidth = 1.7..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    if (kind == ChartKind.baseline) {
      final level = baselineLevel.isFinite
          ? baselineLevel.clamp(0.0, 1.0).toDouble() : .5;
      final base = scale.height * (1 - level);
      final fill = Path.from(main)..lineTo(x(end - 1), base)
        ..lineTo(x(start), base)..close();
      void drawSide(Rect clip, Color color) {
        canvas.save();
        canvas.clipRect(clip);
        canvas.drawPath(fill, Paint()..color = color.withValues(alpha: .21));
        canvas.drawPath(main, stroke..color = color);
        if (end-start == 1) {
          canvas.drawCircle(Offset(x(start),y(value(candles[start]))), 1.4,
            Paint()..color = color);
        }
        canvas.restore();
      }
      final up = Color(settings.bodyBull), down = Color(settings.bodyBear);
      drawSide(Rect.fromLTRB(0,0,width,base), scale.inverted ? down : up);
      drawSide(Rect.fromLTRB(0,base,width,scale.height), scale.inverted ? up : down);
      canvas.drawLine(Offset(0,base),Offset(width,base),
        Paint()..color = lineColor.withValues(alpha: .45)..strokeWidth = 1);
      return;
    }
    if (kind == ChartKind.area) {
      final fill = Path.from(main)..lineTo(x(end - 1), scale.height)
        ..lineTo(x(start), scale.height)..close();
      canvas.drawPath(fill, Paint()..shader = LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [lineColor.withValues(alpha: .33), lineColor.withValues(alpha: .015)],
      ).createShader(Rect.fromLTWH(0, 0, width, scale.height)));
    } else if (kind == ChartKind.hlcArea) {
      final fill = trace(high);
      for (var i = end - 1; i >= start; i--) {
        fill.lineTo(x(i), y(low(candles[i])));
      }
      fill.close();
      canvas.drawPath(fill, Paint()..color = lineColor.withValues(alpha: .15));
      final envelope = Paint()..color = lineColor.withValues(alpha: .68)
        ..strokeWidth = .9..style = PaintingStyle.stroke;
      canvas.drawPath(trace(high), envelope);
      canvas.drawPath(trace(low), envelope);
    }
    canvas.drawPath(main, stroke);
    if (kind == ChartKind.markedLine || end - start == 1) {
      final point = Paint()..color = lineColor;
      final radius = math.min(2.5, viewport.barWidth * .26);
      for (var i = start; i < end; i++) {
        canvas.drawCircle(Offset(x(i), y(value(candles[i]))), radius, point);
      }
    }
  }
}
