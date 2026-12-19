import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_series_renderer.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('OHLC sources follow each price input without mutating a candle', () {
    const c = TradeCandle(12, 18, 6, 9, sourceVolume: 12345);
    expect(ChartPriceInput.values.map((kind) => kind.read(c)),
        [9, 12, 18, 6, 12, 11, 11.25]);
    expect(c.close, 9);
    expect(c.sourceVolume, 12345);
    expect(ChartSeriesRenderer.allowsPriceInput(ChartKind.hlcArea), isFalse);
  });

  test('baseline fraction preserves raw prices across axis orientation', () {
    for (final inverted in [false, true]) {
      final logarithmic =
          ChartPriceScale(16, 256, 120, logarithmic: true, inverted: inverted);
      final y = logarithmic.yForPriceFraction(.25);
      expect(y, inverted ? 30 : 90);
      expect(logarithmic.price(y), closeTo(32, 1e-10));
      final percent = ChartPriceScale(100, 200, 120,
          referenceMode: ChartPriceReferenceMode.percent,
          referencePrice: 125,
          inverted: inverted);
      expect(percent.price(percent.yForPriceFraction(.25)), 125);
      expect(percent.axisValue(percent.price(percent.yForPriceFraction(.25))),
          0);
    }
  });

  test('Columns are price heights independent of volume; baseline moves in pane', () async {
    const width = 100.0, height = 100.0;
    const axis = ChartPriceScale(0, 100, height);
    const view = ChartViewport(barWidth: 20, rightMarginBars: .5);
    const c = [
      TradeCandle(40, 60, 10, 20, sourceVolume: 100000),
      TradeCandle(30, 90, 20, 80, sourceVolume: 1),
    ];
    Future<ByteData?> pixels(ChartKind kind, {double level = .5,
        ChartPriceInput input = ChartPriceInput.close,
        ChartPriceScale scale = axis}) async {
      final recorder = ui.PictureRecorder();
      ChartSeriesRenderer.paint(Canvas(recorder), kind, c, view, scale,
          const ChartSymbolSettings(), width, 0, c.length,
          lineColor: const Color(0xff2244cc), baselineLevel: level, priceInput: input);
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(width.toInt(), height.toInt());
        try { return await image.toByteData(format: ui.ImageByteFormat.rawRgba); }
        finally { image.dispose(); }
      } finally { picture.dispose(); }
    }
    int alpha(ByteData? img, int x, int y) => img!.getUint8((y * 100 + x)*4+3);
    final x0 = view.chartX(index:0,candleCount:2,plotWidth:width).round();
    final x1 = view.chartX(index:1,candleCount:2,plotWidth:width).round();
    final colClose = await pixels(ChartKind.columns);
    expect(alpha(colClose, x0, 82), 255);
    expect(alpha(colClose, x0, 75), 0);
    expect(alpha(colClose, x1, 22), 255);
    final colHigh = await pixels(ChartKind.columns, input: ChartPriceInput.high);
    expect(alpha(colHigh, x0, 45), 255);
    expect(alpha(colHigh, x0, 35), 0);
    final half = await pixels(ChartKind.baseline);
    final raised = await pixels(ChartKind.baseline, level: .75);
    // x=10 is far outside the observed trace; only the baseline crosses it.
    expect(alpha(half, 10, 49), greaterThan(0));
    expect(alpha(half, 10, 24), 0);
    expect(alpha(raised, 10, 24), greaterThan(0));
    expect(alpha(raised, 10, 49), 0);
    final inverted = await pixels(ChartKind.baseline, level: .75,
        scale: const ChartPriceScale(0, 100, height, inverted: true));
    // The same 75%-price threshold crosses y=75 instead of y=25.
    expect(alpha(inverted, 10, 74), greaterThan(0));
    expect(alpha(inverted, 10, 24), 0);
  });
}
