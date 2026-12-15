import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/candle_prefix.dart';
import 'package:tradelab_flutter/chart/chart_axis_ticks.dart';
import 'package:tradelab_flutter/chart/chart_bollinger.dart';
import 'package:tradelab_flutter/chart/chart_candle_readout.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_price_rectangle.dart';
import 'package:tradelab_flutter/chart/chart_scale_settings.dart';
import 'package:tradelab_flutter/chart/chart_series_renderer.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  const viewport = ChartViewport(barWidth: 10);
  final candles = List.generate(100, (i) {
    final p = 100 + i.toDouble();
    return TradeCandle(p, p + 2, p - 2, p);
  });

  test('logarithmic and inverted coordinates round trip actual price anchors', () {
    for (final inverted in [false, true]) {
      final scale = ChartPriceScale.visible(candles, viewport, 300, 400,
        logarithmic: true, inverted: inverted);
      expect(scale.usesLogarithmic, isTrue);
      expect(scale.inverted, inverted);
      expect(scale.minimum, lessThan(168));
      expect(scale.maximum, greaterThan(201));
      for (final p in [168.0, 180.123456, 201.0]) {
        expect(scale.price(scale.y(p)), closeTo(p, 1e-9));
        expect(scale.prepareYForFrame()(p), closeTo(scale.y(p), 1e-9));
      }
      final up = scale.y(201);
      final down = scale.y(168);
      expect(inverted ? up > down : up < down, isTrue);
      expect(scale.translatedPrice(180, 0), 180);
      final movedA = scale.translatedPrice(180, 25)!;
      final movedB = scale.translatedPrice(195, 25)!;
      expect(scale.y(movedA) - scale.y(180), closeTo(25, 1e-9));
      expect(movedB / movedA, closeTo(195 / 180, 1e-9));
    }
  });

  test('manual price axis zoom maintains the same touched price for all modes', () {
    for (final log in [false, true]) {
      for (final inverted in [false, true]) {
        final scale = ChartPriceScale.visible(candles, viewport, 300, 400,
          logarithmic: log, inverted: inverted);
        const anchor = 133.0;
        final zoomed = scale.dragPriceAxis(deltaY: -40, focalY: anchor);
        expect(zoomed.maximum - zoomed.minimum,
          lessThan(scale.maximum - scale.minimum));
        expect(zoomed.price(anchor), closeTo(scale.price(anchor), 1e-8));
        final restored = zoomed.dragPriceAxis(deltaY: 40, focalY: anchor);
        expect(restored.minimum, closeTo(scale.minimum, 1e-8));
        expect(restored.maximum, closeTo(scale.maximum, 1e-8));
        expect(zoomed.withHeight(800).price(anchor * 2),
          closeTo(zoomed.price(anchor), 1e-9));
        expect(scale.dragPriceAxis(deltaY: double.nan, focalY: anchor), same(scale));
      }
    }
  });

  test('percent and indexed ruler labels use first visible source close without mutating price geometry', () {
    final pct = ChartPriceScale.visible(candles, viewport, 300, 400,
      referenceMode: ChartPriceReferenceMode.percent);
    final idx = ChartPriceScale.visible(candles, viewport, 300, 400,
      referenceMode: ChartPriceReferenceMode.indexed100);
    final plain = ChartPriceScale.visible(candles, viewport, 300, 400);
    expect(pct.referencePrice, 170);
    expect(pct.axisValue(170), closeTo(0, 1e-9));
    expect(idx.axisValue(170), closeTo(100, 1e-9));
    expect(pct.axisLabel(170, 2), '0.00%');
    expect(idx.axisLabel(170, 2), '100.00');
    expect(pct.y(184), plain.y(184));
    expect(idx.marketPriceForAxisValue(idx.axisValue(184)), closeTo(184, 1e-9));
    expect(pct.marketPriceForAxisValue(pct.axisValue(184)), closeTo(184, 1e-9));
    final ticks = ChartAxisTicks.forScale(pct).toList();
    expect(ticks, isNotEmpty);
    expect(ticks.every((v) => v >= pct.minimum - 1e-9 && v <= pct.maximum + 1e-9), isTrue);
    final prefix = CandlePrefix(candles, 40);
    final historical = ChartPriceScale.visible(prefix, viewport, 300, 400,
      referenceMode: ChartPriceReferenceMode.percent);
    expect(historical.referencePrice, 110);
    expect(historical.maximum, lessThan(145));
    final whitespace = ChartPriceScale.visible(prefix,
      const ChartViewport(barWidth: 10, rightMarginBars: 100), 300, 400);
    expect(whitespace.minimum, greaterThan(100));
    expect(whitespace.maximum, lessThan(145));
  });

  test('logarithmic ruler falls back safely with nonpositive prices, broad ticks stay genuine', () {
    const invalid = [TradeCandle(0, 1, -1, 0)];
    final scale = ChartPriceScale.visible(invalid, viewport, 100, 200,
      logarithmic: true);
    expect(scale.usesLogarithmic, isFalse);
    expect(scale.price(scale.y(0)), closeTo(0, 1e-9));
    final broad = ChartPriceScale(.1, 1000, 500, logarithmic: true);
    final marks = ChartAxisTicks.forScale(broad).toList();
    expect(marks, containsAllInOrder([.1, .2, .5, 1, 2, 5, 10, 20, 50, 100]));
    expect(marks.every((v) => v.isFinite && v > 0), isTrue);
  });

  test('inverted rectangle top/bottom handles still edit correct source prices', () {
    const rectangle = ChartPriceRectangle(startIndex: 80, endIndex: 90,
      upper: 190, lower: 175);
    const scale = ChartPriceScale(160, 210, 300, inverted: true);
    final area = PriceRectangleGeometry.rect(rectangle, viewport, scale, 100, 300);
    expect(area.top, scale.y(175));
    expect(area.bottom, scale.y(190));
    final resized = rectangle.withHandle(PriceRectangleHandle.topCenter,
      85, 172, inverted: true)!;
    expect(resized.lower, 172);
    expect(resized.upper, 190);
    expect(rectangle.withHandle(PriceRectangleHandle.bottomCenter,
      85, 180, inverted: true)!.upper, 180);
    expect(rectangle.withHandle(PriceRectangleHandle.topCenter,
      85, 191, inverted: true), isNull);
  });

  test('Bollinger population deviation, warmup, parameter cache and causal prefix', () {
    final cache = ChartBollingerCache();
    final bands = cache.valuesFor(candles, 5, 2);
    expect(bands.basis.take(4), everyElement(isNull));
    expect(bands.basis[4], closeTo(102, 1e-10));
    expect(bands.upper[4], closeTo(102 + 2 * math.sqrt(2), 1e-10));
    expect(bands.lower[4], closeTo(102 - 2 * math.sqrt(2), 1e-10));
    expect(cache.valuesFor(candles, 5, 2), same(bands));
    final prefix = cache.valuesFor(CandlePrefix(candles, 40), 5, 2);
    expect(prefix.basis, bands.basis.take(40).toList());
    expect(prefix.upper, bands.upper.take(40).toList());
    expect(prefix.lower, bands.lower.take(40).toList());
    expect(cache.valuesFor(candles, 5, 3).upper[4],
      closeTo(102 + 3 * math.sqrt(2), 1e-10));
    expect(() => ChartBollinger.calculate(candles, length: 1), throwsArgumentError);
  });

  test('rolling bands match an independent two-pass oracle at tiny price changes', () {
    final data = List.generate(1500, (i) {
      final p = 100000 + math.sin(i * .3) * .0002;
      return TradeCandle(p, p, p, p);
    });
    for (final length in [2, 20, 500]) {
      final bands = ChartBollinger.calculate(data, length: length);
      for (var i = length - 1; i < data.length; i += 17) {
        final window = data.sublist(i - length + 1, i + 1);
        final first = window.first.close;
        final meanOffset = window.fold(0.0, (s, b) => s + b.close - first) / length;
        final mean = first + meanOffset;
        final variance = window.fold(0.0, (s, b) {
          final d = b.close - mean;
          return s + d * d;
        }) / length;
        expect(bands.basis[i], closeTo(mean, 1e-8));
        expect(bands.upper[i], closeTo(mean + 2 * math.sqrt(variance), 1e-8));
        expect(bands.lower[i], closeTo(mean - 2 * math.sqrt(variance), 1e-8));
      }
    }
  });

  test('Stochastic ROC CCI known-value warmups and selected lengths', () {
    const st = (length: 5, slow: 2, signal: 3);
    final stochastic = ChartStudyEngine.calculate(candles, ChartStudy.stochastic,
      parameters: st);
    expect(stochastic[0].values[4], isNull);
    expect(stochastic[0].values[5], closeTo(75, 1e-9));
    expect(stochastic[1].values[6], isNull);
    expect(stochastic[1].values[7], closeTo(75, 1e-9));
    final roc = ChartStudyEngine.calculate(candles, ChartStudy.roc,
      parameters: (length: 3, slow: 0, signal: 0));
    expect(roc.single.values[2], isNull);
    expect(roc.single.values[3], closeTo(3, 1e-9));
    final cci = ChartStudyEngine.calculate(candles, ChartStudy.cci,
      parameters: (length: 5, slow: 0, signal: 0));
    expect(cci.single.values[3], isNull);
    expect(cci.single.values[4], closeTo(2 / (.015 * 1.2), 1e-8));
    final domain = ChartStudyDomain.visible(ChartStudy.stochastic, stochastic,
      viewport, 300, candles.length);
    expect((domain.minimum, domain.maximum), (0.0, 100.0));
    for (final study in [ChartStudy.stochastic, ChartStudy.roc, ChartStudy.cci]) {
      final all = ChartStudyEngine.calculate(candles, study);
      final prefix = ChartStudyEngine.calculate(CandlePrefix(candles, 40), study);
      for (var i = 0; i < all.length; i++) {
        expect(prefix[i].values, all[i].values.take(40).toList());
      }
    }
  });

  test('source-selected OHLC readout refuses whitespace and unrevealed candles', () {
    final prefix = CandlePrefix(candles, 40);
    final latest = ChartCandleReadout.resolve(prefix, viewport, 300)!;
    expect(latest.index, 39);
    expect(latest.candle.close, 139);
    expect(latest.change, 1);
    final x = viewport.chartX(index: 25, candleCount: prefix.length, plotWidth: 300);
    final selected = ChartCandleReadout.resolve(prefix, viewport, 300, touchX: x)!;
    expect(selected.index, 25);
    expect(selected.candle.open, 125);
    final padded = const ChartViewport(barWidth: 10, rightMarginBars: 10);
    expect(ChartCandleReadout.resolve(prefix, padded, 300, touchX: 299), isNull);
    expect(ChartCandleReadout.resolve([], viewport, 300), isNull);
  });

  test('new preferences roundtrip with old data, pane order and validation', () {
    final prefs = ChartIndicatorPreferences(bollinger: true, bollingerLength: 34,
      bollingerFactor: 2.5, studyFraction: .4,
      active: [ChartStudy.cci, ChartStudy.stochastic, ChartStudy.roc]);
    final decoded = ChartIndicatorPreferences.decode(prefs.encode());
    expect(decoded.encode(), prefs.encode());
    final old = ChartIndicatorPreferences.decode('{"version":1,"sma":true}');
    expect(old.sma, isTrue);
    expect(old.bollinger, isFalse);
    expect(old.bollingerLength, 20);
    expect(old.studyFraction, isNull);
    final invalid = ChartIndicatorPreferences.decode(
      '{"version":1,"bollingerLength":1,"bollingerFactor":-1,"studyFraction":3}');
    expect(invalid.bollingerLength, 20);
    expect(invalid.bollingerFactor, 2);
    expect(invalid.studyFraction, isNull);
    final scale = const ChartScaleSettings().copyWith(
      scaleMode: 'لوغاريتمي', inverted: true);
    expect(ChartScaleSettings.decode(scale.encode()).inverted, isTrue);
    expect(ChartScaleSettings.decode(scale.encode()).scaleMode, 'لوغاريتمي');
    expect(ChartScaleSettings.decode('{"scaleMode":"broken"}').scaleMode, 'تلقائي');
  });

  testWidgets('ten OHLC renderers draw distinct actual pixels in both axis directions', (tester) async {
    final data = List.generate(80, (i) {
      final p = 100 + i * .5 + math.sin(i * .45) * 4;
      final close = p + (i.isEven ? 1.2 : -.8);
      return TradeCandle(p, math.max(p, close) + 2, math.min(p, close) - 1, close);
    });
    final kinds = ChartKind.values.where(ChartSeriesRenderer.handles).toList();
    const expected = {ChartKind.bars, ChartKind.hollowCandles, ChartKind.line,
      ChartKind.markedLine, ChartKind.steppedLine, ChartKind.area,
      ChartKind.hlcArea, ChartKind.baseline, ChartKind.columns, ChartKind.highLow};
    expect(kinds.toSet(), expected);
    expect(kinds, hasLength(expected.length));
    for (final inverted in [false, true]) {
      final pixels = <String>{};
      final scale = ChartPriceScale.visible(data, viewport, 300, 200,
        inverted: inverted, logarithmic: true);
      for (final kind in kinds) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.clipRect(const Rect.fromLTWH(0, 0, 300, 200));
        final (start, end) = viewport.visibleIndices(plotWidth: 300,
          candleCount: data.length);
        ChartSeriesRenderer.paint(canvas, kind, data, viewport, scale,
          const ChartSymbolSettings(), 300, start, end);
        final picture = recorder.endRecording();
        final signature = await tester.runAsync(() async {
          final image = await picture.toImage(300, 200);
          try {
            final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
            expect(bytes, isNotNull);
            final raw = bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
            expect(raw.where((x) => x != 0), isNotEmpty);
            return base64Encode(raw);
          } finally { image.dispose(); }
        });
        picture.dispose();
        expect(signature, isNotNull);
        pixels.add(signature!);
      }
      expect(pixels.length, expected.length, reason: 'Every admitted type has distinct pixels.');
    }
  });
}
