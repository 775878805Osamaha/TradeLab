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
