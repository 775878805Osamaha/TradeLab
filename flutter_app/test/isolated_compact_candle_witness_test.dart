import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

import 'isolated_filled_candle_witness.dart';

void main() {
  testWidgets('isolated thin-candle option keeps separate one-pixel columns', (
    tester,
  ) async {
    const bars = [
      TradeCandle(103, 107, 102, 106),
      TradeCandle(107, 109, 102, 103),
      TradeCandle(104, 108, 101, 105),
    ];
    const symbols = ChartSymbolSettings();
    const viewport = ChartViewport(barWidth: 2.25);
    const scale = ChartPriceScale(100, 110, 20);
    final evidence = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)
        ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      paintIsolatedFilledCandles(
        canvas: canvas,
        candles: bars,
        viewport: viewport,
        scale: scale,
        symbols: symbols,
        plotWidth: 9,
        first: 0,
        end: bars.length,
        compactThinCandles: true,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(9, 20);
      try {
        final data = (await image.toByteData())!;
        final observed = <int, Map<int, List<int>>>{};
        for (var y = 0; y < 20; y++) {
          for (var x = 0; x < 9; x++) {
            final value = data.getUint32((y * 9 + x) * 4);
            if (value == 0xffffffff) continue;
            (observed[value] ??= {}).putIfAbsent(x, () => []).add(y);
          }
        }
        return observed;
      } finally {
        image.dispose();
        picture.dispose();
      }
    });
    expect(evidence, {
      0x089981ff: {
        3: List.generate(10, (i) => 6 + i),
        7: List.generate(14, (i) => 4 + i),
      },
      0xf23645ff: {5: List.generate(14, (i) => 2 + i)},
    });
  });
}
