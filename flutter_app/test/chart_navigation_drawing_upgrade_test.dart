import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/candle_prefix.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_line_geometry.dart';
import 'package:tradelab_flutter/chart/chart_rolling_extrema.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  test('time ruler zoom anchors real candle positions and reverses instantly at limits', () {
    const width = 300.0, count = 500;
    const before = ChartViewport(barWidth: 10, scrollBars: 200);
    final x = before.chartX(index: 288, candleCount: count, plotWidth: width);
    expect(x, inInclusiveRange(0, width));
    final zoom = before.dragTimeAxis(deltaX: 80, anchorX: x,
      plotWidth: width, candleCount: count);
    expect(zoom.barWidth, greaterThan(before.barWidth));
    expect(zoom.chartX(index: 288, candleCount: count, plotWidth: width), closeTo(x, 1e-9));
    final reset = zoom.dragTimeAxis(deltaX: -80, anchorX: x,
      plotWidth: width, candleCount: count);
    expect(reset.barWidth, closeTo(before.barWidth, 1e-9));
    expect(reset.scrollBars, closeTo(before.scrollBars, 1e-9));
    var atLimit = zoom;
    for (var i = 0; i < 10; i++) {
      atLimit = atLimit.dragTimeAxis(deltaX: 120, anchorX: x,
        plotWidth: width, candleCount: count);
    }
    expect(atLimit.barWidth, ChartViewport.maxBarWidth);
    final reverse = atLimit.dragTimeAxis(deltaX: -1, anchorX: x,
      plotWidth: width, candleCount: count);
    expect(reverse.barWidth, lessThan(atLimit.barWidth));
    expect(before.dragTimeAxis(deltaX: double.nan, anchorX: x,
      plotWidth: width, candleCount: count), same(before));
    expect(before.indexAt(x: double.nan, plotWidth: width, candleCount: count), isNull);
    expect(const ChartViewport(barWidth: 0).indexAt(x: 10,
      plotWidth: width, candleCount: count), isNull);
  });

  const bounds = Rect.fromLTWH(0, 0, 300, 200);
  const a = Offset(40, 100), b = Offset(100, 80), c = Offset(110, 130);
  test('ellipse shares exact clipped stroke geometry between rendering and hit test', () {
    final lines = ChartLineGeometry.strokes(tool: ChartDrawingTool.ellipse,
      start: const Offset(30, 40), end: const Offset(130, 100), bounds: bounds);
    expect(lines.length, greaterThanOrEqualTo(48));
    expect((lines.first.start - lines.last.end).distance, lessThan(1e-8));
    final left = const Offset(30, 70);
    expect(lines.map((l) => ChartLineGeometry.distanceToStroke(left, l)).reduce(math.min),
      lessThan(1e-7));
    expect(lines.map((l) => ChartLineGeometry.distanceToStroke(const Offset(80, 70), l)).reduce(math.min),
      greaterThan(25));
  });

  test('Fibonacci time projection uses bar distance, not invented timestamps', () {
    final lines = ChartLineGeometry.strokes(tool: ChartDrawingTool.fibonacciTimeZone,
      start: const Offset(20, 50), end: const Offset(40, 70), bounds: bounds);
    expect(lines.map((l) => l.start.dx), [20, 40, 60, 80, 120, 180, 280]);
    for (final l in lines) {
      expect(l.start.dy, 0);
      expect(l.end.dy, 200);
      expect(l.start.dx, l.end.dx);
    }
    expect(ChartLineGeometry.strokes(tool: ChartDrawingTool.fibonacciTimeZone,
      start: a, end: a, bounds: bounds), isEmpty);
  });

  test('three-anchor channel tools and fork retain intended slope and placement', () {
    final fork = ChartLineGeometry.strokes(tool: ChartDrawingTool.pitchfork,
      start: a, end: b, offset: c, bounds: bounds);
    expect(fork.length, 3);
    expect(fork.map((l) => l.start), [a, b, c]);
    double slope(ChartStroke line) => (line.end.dy - line.start.dy) /
        (line.end.dx - line.start.dx);
    for (final line in fork) { expect(slope(line), closeTo(5 / 65, 1e-9)); }
    final flat = ChartLineGeometry.strokes(tool: ChartDrawingTool.flatTopBottom,
      start: a, end: b, offset: c, bounds: bounds);
    expect(flat[0], (start: a, end: b));
    expect(flat[1], (start: const Offset(40, 130), end: const Offset(100, 130)));
    final disjoint = ChartLineGeometry.strokes(tool: ChartDrawingTool.disjointChannel,
      start: a, end: b, offset: c, bounds: bounds);
    expect(disjoint[1], (start: c, end: c + (b - a)));
    final channel = ChartLineGeometry.strokes(tool: ChartDrawingTool.fibonacciChannel,
      start: a, end: b, offset: c, bounds: bounds);
    expect(channel.length, greaterThan(3));
    for (final line in channel) { expect(slope(line), closeTo(-1 / 3, 1e-9)); }
    for (final tool in [ChartDrawingTool.pitchfork, ChartDrawingTool.flatTopBottom,
        ChartDrawingTool.disjointChannel, ChartDrawingTool.fibonacciChannel]) {
      expect(tool.threeAnchors, isTrue);
      final drawing = ChartPattern(tool: tool, start: const ChartAnchor(10, 100),
        end: const ChartAnchor(15, 110), offsetAnchor: const ChartAnchor(20, 105));
      expect(drawing.visibleAt(20), isFalse);
      expect(drawing.visibleAt(21), isTrue);
      expect(drawing.shifted(200).offsetAnchor!.index, 220);
      expect(drawing.withEndpoint(ChartAnchorEndpoint.offset,
        const ChartAnchor(21, 106)).offsetAnchor!.price, 106);
    }
  });

  test('all new shapes clip finite strokes and reject invalid coordinates', () {
    for (final tool in [ChartDrawingTool.ellipse, ChartDrawingTool.fibonacciTimeZone,
      ChartDrawingTool.fibonacciChannel, ChartDrawingTool.flatTopBottom,
      ChartDrawingTool.disjointChannel, ChartDrawingTool.pitchfork]) {
      final lines = ChartLineGeometry.strokes(tool: tool, start: const Offset(-80, 180),
        end: const Offset(180, 40), offset: const Offset(200, 250), bounds: bounds);
      expect(lines, isNotEmpty);
      for (final line in lines) {
        for (final point in [line.start, line.end]) {
          expect(point.dx, inInclusiveRange(-1e-8, 300 + 1e-8));
          expect(point.dy, inInclusiveRange(-1e-8, 200 + 1e-8));
        }
      }
      expect(ChartLineGeometry.strokes(tool: tool,
        start: const Offset(double.nan, 20), end: b, offset: c, bounds: bounds), isEmpty);
    }
  });

  test('rolling extremes match brute force at 1, 14, 500 bars including invalid window recovery', () {
    final random = math.Random(827);
    final source = List.generate(1600, (i) {
      final low = random.nextDouble() * 300;
      return (high: i == 600 ? double.nan : low + random.nextDouble() * 20, low: low);
    });
    for (final length in [1, 14, 500]) {
      final deque = ChartRollingExtrema(length);
      for (var i = 0; i < source.length; i++) {
        final actual = deque.add(source[i].high, source[i].low);
        if (i + 1 < length) { expect(actual, isNull); continue; }
        final window = source.sublist(i - length + 1, i + 1);
        if (window.any((v) => !v.high.isFinite)) { expect(actual, isNull); continue; }
        expect(actual, (high: window.map((v) => v.high).reduce(math.max),
          low: window.map((v) => v.low).reduce(math.min)));
      }
    }
  });

  test('four studies match independent arithmetic across 5334 closed reference OHLC candles', () {
    final rows = const LineSplitter().convert(File(
      'test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv').readAsStringSync());
    final candles = <TradeCandle>[];
    for (final row in rows.skip(1).take(5334)) {
      final fields = row.substring(row.indexOf(',"') + 2, row.length - 1).split(',');
      expect(fields.first, 'TVC:GOLD');
      final v = fields.skip(2).take(4).map(double.parse).toList();
      candles.add(TradeCandle(v[0], v[1], v[2], v[3]));
    }
    expect(candles.length, 5334);
    final williams = ChartStudyEngine.calculate(candles, ChartStudy.williamsR).single.values;
    final mom = ChartStudyEngine.calculate(candles, ChartStudy.momentum).single.values;
    final ao = ChartStudyEngine.calculate(candles, ChartStudy.awesomeOscillator).single.values;
    final chop = ChartStudyEngine.calculate(candles, ChartStudy.choppiness).single.values;
    expect(williams.take(13), everyElement(isNull));
    expect(mom.take(10), everyElement(isNull));
    expect(ao.take(33), everyElement(isNull));
    expect(chop.take(13), everyElement(isNull));
    double medianAverage(int i, int length) => candles.sublist(i - length + 1, i + 1)
      .fold(0.0, (sum, b) => sum + (b.high + b.low) / 2) / length;
    for (var i = 33; i < candles.length; i++) {
      final c = candles[i];
      final window = candles.sublist(i - 13, i + 1);
      final high = window.map((b) => b.high).reduce(math.max);
      final low = window.map((b) => b.low).reduce(math.min);
      if (high > low) {
        expect(williams[i], closeTo(-100 * (high - c.close) / (high - low), 1e-8));
        var tr = 0.0;
        for (var j = i - 13; j <= i; j++) {
          final b = candles[j], p = candles[j - 1].close;
          tr += math.max(b.high - b.low, math.max((b.high - p).abs(), (b.low - p).abs()));
        }
        expect(chop[i], closeTo(100 * math.log(tr / (high - low)) / math.log(14), 1e-7));
      }
      expect(mom[i], closeTo(c.close - candles[i - 10].close, 1e-10));
      expect(ao[i], closeTo(medianAverage(i, 5) - medianAverage(i, 34), 1e-7));
    }
    for (final study in [ChartStudy.williamsR, ChartStudy.momentum,
      ChartStudy.awesomeOscillator, ChartStudy.choppiness]) {
      final all = ChartStudyEngine.calculate(candles, study);
      final cache = ChartStudyCache();
      final prefix = CandlePrefix(candles, 1000);
      final lines = cache.valuesFor(prefix, study);
      expect(cache.valuesFor(prefix, study), same(lines));
      expect(lines.single.values, all.single.values.take(1000).toList());
    }
    final domain = ChartStudyDomain.visible(ChartStudy.williamsR,
      ChartStudyEngine.calculate(candles, ChartStudy.williamsR),
      const ChartViewport(), 300, candles.length);
    expect((domain.minimum, domain.maximum), (-100.0, 0.0));
  });
}
