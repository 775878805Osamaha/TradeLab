import 'dart:math' as math;
import 'dart:ui';

import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

/// Off-screen QA only. Mirrors the confirmed-candle body and wick rules of
/// the production screen's private default painter, while using its shared
/// viewport and price scale. The production screen is not loaded or changed.
void paintIsolatedFilledCandles({
  required Canvas canvas,
  required List<TradeCandle> candles,
  required ChartViewport viewport,
  required ChartPriceScale scale,
  required ChartSymbolSettings symbols,
  required double plotWidth,
  required int first,
  required int end,
  bool snapThinWicks = false,
  bool compactThinCandles = false,
}) {
  final y = scale.prepareYForFrame();
  final paints = {
    for (final rising in [false, true])
      rising: (
        Paint()..color = Color(rising ? symbols.wickBull : symbols.wickBear),
        Paint()..color = Color(rising ? symbols.bodyBull : symbols.bodyBear),
        Paint()
          ..color = Color(rising ? symbols.borderBull : symbols.borderBear)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      ),
  };
  final half = viewport.barWidth * .34;
  final compact =
      compactThinCandles && viewport.barWidth >= 1.5 && viewport.barWidth < 3;
  for (var i = first; i < end; i++) {
    final candle = candles[i];
    final rising = symbols.colorByPreviousClose && i > 0
        ? candle.close >= candles[i - 1].close
        : candle.positive;
    final (wick, body, border) = paints[rising]!;
    final center = viewport.chartX(
      index: i,
      candleCount: candles.length,
      plotWidth: plotWidth,
    );
    if (center < -viewport.barWidth || center > plotWidth + viewport.barWidth) {
      continue;
    }
    if (compact) {
      // At DPR=1 a 1–3 px slot cannot support independent wick, fill and
      // double side borders. Use one integer-aligned column. This is an
      // off-screen raster experiment; it does not round prices or move bars.
      final x = center.floorToDouble();
      final high = y(candle.high).floorToDouble();
      final low = math.max(high + 1, y(candle.low).ceilToDouble());
      final open = y(candle.open);
      final close = y(candle.close);
      final bodyTop = math.min(open, close).floorToDouble();
      final bodyBottom = math.max(
        bodyTop + 1,
        math.max(open, close).ceilToDouble(),
      );
      if (symbols.wickVisible) {
        canvas.drawRect(Rect.fromLTRB(x, high, x + 1, low), wick);
      }
      if (symbols.bodyVisible || symbols.borderVisible) {
        if (symbols.borderVisible && !symbols.bodyVisible) {
          // In a one-pixel column the two side borders coincide by design.
          canvas.drawRect(
            Rect.fromLTRB(x, bodyTop, x + 1, bodyBottom),
            Paint()..color = border.color,
          );
        } else {
          canvas.drawRect(Rect.fromLTRB(x, bodyTop, x + 1, bodyBottom), body);
        }
      }
      continue;
    }
    if (symbols.wickVisible) {
      final x = snapThinWicks ? center.floorToDouble() + .5 : center;
      canvas.drawLine(
        Offset(x, y(candle.high)),
        Offset(x, y(candle.low)),
        wick,
      );
    }
    final open = y(candle.open);
    final close = y(candle.close);
    final rect = Rect.fromLTRB(
      center - half,
      math.min(open, close),
      center + half,
      math.max(open, close) + 1,
    );
    if (symbols.bodyVisible) canvas.drawRect(rect, body);
    if (symbols.borderVisible) canvas.drawRect(rect, border);
  }
}
