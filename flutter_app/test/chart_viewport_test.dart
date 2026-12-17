import 'package:tradelab_flutter/chart/chart_price_label_layout.dart';
import 'package:tradelab_flutter/chart/chart_drawing_drag.dart';
import 'dart:async';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:tradelab_flutter/chart/chart_study_engine.dart';
import 'package:tradelab_flutter/chart/chart_study_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/chart_volume_layout.dart';
import 'package:tradelab_flutter/chart/chart_source_time_grid.dart';
import 'package:tradelab_flutter/chart/chart_time_axis_label_layout.dart';
import 'package:tradelab_flutter/chart/chart_crosshair_time_label.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_sma.dart';
import 'package:tradelab_flutter/chart/chart_ema.dart';
import 'package:tradelab_flutter/chart/chart_supertrend.dart';
import 'package:tradelab_flutter/chart/candle_prefix.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

void main() {
  test('log autoscale keeps finite observed extrema even when padding overflows', () {
    for (final (low, high) in [
      (double.minPositive, double.minPositive),
      (1.0, double.maxFinite),
      (double.minPositive, double.maxFinite),
    ]) {
      for (final inverted in [false, true]) {
        final scale = ChartPriceScale.visible(
          [TradeCandle(low, high, low, high)],
          const ChartViewport(), 320, 400,
          logarithmic: true, inverted: inverted,
          topMarginPercent: 40, bottomMarginPercent: 40,
        );
        expect(scale.usesLogarithmic, isTrue);
        expect(scale.minimum, lessThanOrEqualTo(low));
        expect(scale.maximum, greaterThanOrEqualTo(high));
        expect(scale.y(low).isFinite && scale.y(high).isFinite, isTrue);
      }
    }
  });

  test('crosshair rejects overflow from finite dimensions without pinning a candle', () {
    const subnormal = ChartViewport(barWidth: 5e-324);
    expect(subnormal.indexAt(x: 0, plotWidth: 320, candleCount: 44), isNull);
    for (final sticky in [false, true]) {
      final result = ChartCrosshairSnap.resolve(
        viewport: subnormal, touchX: 0, plotWidth: 320,
        candleCount: 44, stickToVisible: sticky,
      );
      expect(result.x, 0);
      expect(result.index, isNull);
      const normal = ChartViewport(barWidth: 5);
      final x = normal.chartX(index: 27, candleCount: 50, plotWidth: 400);
      final hit = ChartCrosshairSnap.resolve(
        viewport: normal, touchX: x, plotWidth: 400, candleCount: 50,
        stickToVisible: sticky,
      );
      expect(hit.index, 27);
      expect(hit.x, x);
    }
  });


  test('volume uses actual x positions and never normalizes against forming or off-screen bars', () {
    const view=ChartViewport(barWidth:12,rightMarginBars:2);
    final source=List<TradeCandle>.filled(50,const TradeCandle(10,12,9,11));
    source[0]=const TradeCandle(10,12,9,11,sourceVolume:99999);
    source[45]=const TradeCandle(10,12,9,11,sourceVolume:30);
    source[46]=const TradeCandle(11,12,9,10,sourceVolume:60);
    source[47]=const TradeCandle(10,12,9,11,sourceVolume:0);
    source[49]=const TradeCandle(10,12,9,11,sourceVolume:99999);
    final volume=ChartVolumeLayout.visible(sourceCandles:source,viewport:view,
      closedCount:49,displayedCount:50,plotWidth:260);
    expect(volume.map((v)=>v.index),[45,46,47]);
    expect(volume.map((v)=>v.fraction),[.5,1.0,0.0]);
    expect(volume.map((v)=>v.rising),[true,false,true]);
    for(final col in volume) {
      expect(col.x,view.chartX(index:col.index,candleCount:50,plotWidth:260));
    }
    expect(ChartVolumeLayout.visible(sourceCandles:source,viewport:view,
      closedCount:0,displayedCount:50,plotWidth:260),isEmpty);
  });

  test('volume preference round-trips and older chart settings default to hidden', () {
    expect(ChartIndicatorPreferences.decode('{"version":1}').volume,isFalse);
    expect(ChartIndicatorPreferences.decode(ChartIndicatorPreferences(volume:true).encode()).volume,isTrue);
    expect(ChartIndicatorPreferences.decode('{"version":1,"volume":1}').volume,isFalse);
  });

  test('flat visible candles stay centered at zero margins in regular and log scales', () {
    for (final sourcePrice in [0.00000001, 3850.25]) {
      final candles = List.filled(24,
          TradeCandle(sourcePrice, sourcePrice, sourcePrice, sourcePrice));
      for (final log in [false, true]) {
        for (final inverted in [false, true]) {
          const height = 240.0;
          final scale = ChartPriceScale.visible(candles, const ChartViewport(), 320, height,
            topMarginPercent: 0, bottomMarginPercent: 0,
            logarithmic: log, inverted: inverted);
          expect(scale.maximum, greaterThan(scale.minimum));
          expect(scale.y(sourcePrice), closeTo(height / 2, 1e-6));
          expect(scale.price(height / 2), closeTo(sourcePrice, sourcePrice * 1e-10));
          expect(scale.usesLogarithmic, log);
        }
      }
    }
  });

  test('price-only domain excludes distant overlays without changing candle data', () {
    const candle = TradeCandle(100, 105, 97, 103);
    final candles = List.filled(40, candle);
    final overlay = List<double?>.filled(40, 1000);
    final memo = ChartPriceScaleMemo();
    const viewport = ChartViewport();
    final wide = memo.valuesFor(candles, viewport, 320, 280, overlays: [overlay]);
    final candleOnly = memo.valuesFor(candles, viewport, 320, 280);
    expect(wide.maximum, greaterThanOrEqualTo(1000));
    expect(candleOnly.maximum, lessThan(110));
    expect(candleOnly.minimum, lessThan(97));
    expect(candles.every((item) => identical(item, candle)), isTrue);
    expect(overlay.every((value) => value == 1000), isTrue);
  });

  test('price domain memo reuses unchanged visible bars and invalidates all price inputs',(){
    final bars=List.generate(120,(i)=>TradeCandle(100+i.toDouble(),104+i.toDouble(),98+i.toDouble(),102+i.toDouble()));
    final overlay=List<double?>.filled(120,250);
    final memo=ChartPriceScaleMemo();
    const a=ChartViewport(barWidth:10,scrollBars:5.2);
    const b=ChartViewport(barWidth:10,scrollBars:5.3);
    final first=memo.valuesFor(bars,a,320,300,overlays:[overlay]);
    expect(memo.valuesFor(bars,b,320,300,overlays:[overlay]),same(first));
    expect(memo.calculations,1);
    for(final scroll in [-100.0,0.0,1.0,5.2,20.0,100.0,150.0]){
      final v=ChartViewport(barWidth:10,scrollBars:scroll);
      for(final log in [false,true]){
        final actual=memo.valuesFor(bars,v,320,300,overlays:[overlay],logarithmic:log);
        final exact=ChartPriceScale.visible(bars,v,320,300,overlays:[overlay],logarithmic:log);
        expect(actual.minimum,exact.minimum);
        expect(actual.maximum,exact.maximum);
        expect(actual.usesLogarithmic,exact.usesLogarithmic);
      }
    }
    final changed=memo.valuesFor(bars,a,320,300,overlays:[overlay]);
    final calculations = memo.calculations;
    final resized = memo.valuesFor(bars,a,320,400,overlays:[overlay]);
    expect(resized.height,400);
    expect(resized.minimum,changed.minimum);
    expect(resized.maximum,changed.maximum);
    expect(resized.y(changed.minimum),closeTo(400,1e-9));
    expect(memo.calculations,calculations);
    expect(memo.valuesFor(bars,a,320,300,overlays:[List.filled(120,500.0)]).maximum,
      greaterThan(changed.maximum));
    final prefix=CandlePrefix(bars,10);
    final limited=memo.valuesFor(prefix,a,320,300);
    expect(limited.maximum,lessThan(150));
  });

  test('closed-bar update preserves the inspected candle even at live edge',(){
    const v=ChartViewport(barWidth:10,rightMarginBars:5);
    final before=v.chartX(index:98,candleCount:100,plotWidth:320);
    final pinned=v.afterAppending(3,preserveAnchor:true);
    expect(pinned.chartX(index:98,candleCount:103,plotWidth:320),before);
    expect(pinned.indexAt(x:before,plotWidth:320,candleCount:103),98);
    final later=pinned.afterAppending(2);
    expect(later.chartX(index:98,candleCount:105,plotWidth:320),before);
    expect(later.jumpToLatest().scrollBars,0);
    expect(v.afterAppending(3),same(v));
    expect(v.afterAppending(0,preserveAnchor:true),same(v));
  });

  test('invalid gesture samples do not alter the viewport', () {
    const v = ChartViewport(barWidth: 10, scrollBars: 12);
    expect(v.pan(deltaX: double.nan, plotWidth: 320, candleCount: 100), same(v));
    expect(v.pan(deltaX: 30, plotWidth: 0, candleCount: 100), same(v));
    expect(v.pan(deltaX: 30, plotWidth: 320, candleCount: 0), same(v));
    for (final scale in [0.0, -1.0, double.nan, double.infinity]) {
      expect(v.pinch(scale: scale, initialFocalX: 100, currentFocalX: 100,
        plotWidth: 320, candleCount: 100), same(v));
    }
    expect(v.pinch(scale: 2, initialFocalX: double.nan, currentFocalX: 100,
      plotWidth: 320, candleCount: 100), same(v));
  });

  test('Replay seeking preserves historical screen anchors and clamps bounds', () {
    const v = ChartViewport(barWidth: 10, scrollBars: 20);
    final x = v.chartX(index: 70, candleCount: 100, plotWidth: 320);
    final forward = v.afterReplaySeek(oldCount: 100, newCount: 108, plotWidth: 320);
    expect(forward.chartX(index: 70, candleCount: 108, plotWidth: 320), x);
    final back = forward.afterReplaySeek(oldCount: 108, newCount: 90, plotWidth: 320);
    expect(back.chartX(index: 70, candleCount: 90, plotWidth: 320), x);
    final far = back.afterReplaySeek(oldCount: 90, newCount: 1, plotWidth: 320);
    expect(far.scrollBars, greaterThanOrEqualTo(-320 / 10 * .68));
    expect(far.scrollBars, lessThanOrEqualTo(0));
    const latest = ChartViewport();
    expect(latest.afterReplaySeek(oldCount: 100, newCount: 120, plotWidth: 320), same(latest));
  });

  test('price-axis badges reserve actual clamped intervals, not center distances', () {
    final layout = ChartPriceLabelReservations(300);
    expect(layout.reserve(3, 30), 0);
    expect(layout.reserve(25, 22), isNull);
    expect(layout.reserve(45, 22), 34);
    expect(layout.reserve(295, 18), 282);
    expect(layout.reserve(275, 22), isNull);
    expect(layout.reserve(275, 22, allowOverlap: true), 264);
    expect(layout.reserve(double.nan, 22), isNull);
    expect(layout.reserve(10, 301), isNull);
    expect(layout.reserve(-1, 22), isNull);
  });

  test('crosshair priority and edge clamping preserve complete price labels', () {
    final layout = ChartPriceLabelReservations(150);
    expect(layout.reserve(147, 18), 132);
    expect(layout.reserve(130, 30), isNull);
    expect(layout.reserve(85, 30), 70);
    expect(layout.reserve(108, 22), isNull);
    expect(layout.reserve(112, 22), 101);
    expect(ChartPriceLabelLayout.top(0, 18, 150), 0);
    expect(ChartPriceLabelLayout.top(150, 18, 150), 132);
  });

  test('off-center horizontal guide grab preserves price at rest and moves only by finger delta', () {
    const scale = ChartPriceScale(100, 200, 400);
    const price = 150.0;
    final initialY = scale.y(price) + 10;
    expect(ChartDrawingDrag.translatedPrice(price, initialY, initialY, scale), price);
    final moved = ChartDrawingDrag.translatedPrice(price, initialY, initialY + 59, scale);
    expect(moved, closeTo(135.25, 1e-9));
    expect(scale.y(moved!) - scale.y(price), closeTo(59, 1e-9));
    expect(ChartDrawingDrag.translatedPrice(price, initialY, initialY - 1000, scale), 200);
    expect(ChartDrawingDrag.translatedPrice(price, initialY, double.nan, scale), isNull);
  });

  test('pattern and rectangle handles preserve their exact grab offsets', () {
    const center = Offset(90, 120);
    const finger = Offset(102, 113);
    expect(ChartDrawingDrag.translatedHandle(center, finger, finger), center);
    expect(ChartDrawingDrag.translatedHandle(center, finger, finger + const Offset(30, -25)),
      const Offset(120, 95));
    expect(ChartDrawingDrag.translatedHandle(center, finger, const Offset(double.infinity, 0)),
      isNull);
  });

  test('pinch permanently transfers drawing gesture to navigation without centroid jump', () {
    final gesture = ChartTouchGesture();
    const initial = ChartViewport(barWidth: 10);
    final pinchStart = gesture.update(viewport: initial, pointerCount: 2,
      focalX: 170, scale: 1, deltaX: 70, plotWidth: 300, candleCount: 200);
    expect(pinchStart, initial);
    expect(gesture.ignoredPointerTransition, isTrue);
    expect(ChartDrawingDrag.yieldsToNavigation(2, gesture.hadMultiTouch), isTrue);
    final zoomed = gesture.update(viewport: initial, pointerCount: 2,
      focalX: 170, scale: 1.4, deltaX: 0, plotWidth: 300, candleCount: 200);
    expect(zoomed.barWidth, greaterThan(initial.barWidth));
    final released = gesture.update(viewport: zoomed, pointerCount: 1,
      focalX: 90, scale: 1, deltaX: -80, plotWidth: 300, candleCount: 200);
    expect(released, zoomed);
    expect(gesture.ignoredPointerTransition, isTrue);
    expect(ChartDrawingDrag.yieldsToNavigation(1, gesture.hadMultiTouch), isTrue);
    expect(ChartDrawingDrag.yieldsToNavigation(1, false), isFalse);
  });

  test('indicator preferences round-trip, retain order and reject damaged fields', () {
    final settings = ChartIndicatorPreferences(
      sma: true, ema: true, supertrend: true, smaLength: 20,
      emaLength: 50, trendLength: 7, trendFactor: 2.5,
      active: [ChartStudy.macd, ChartStudy.rsi],
      parameters: {ChartStudy.macd: (length: 8, slow: 21, signal: 5)},
    );
    final decoded = ChartIndicatorPreferences.decode(settings.encode());
    expect(decoded.encode(), settings.encode());
    final damaged = ChartIndicatorPreferences.decode(jsonEncode({
      'version': 1, 'smaLength': 0, 'emaLength': 501,
      'trendLength': 2.2, 'trendFactor': -1,
      'active': ['macd', 'unknown', 'macd', 'rsi'],
      'parameters': {'macd': {'length': 30, 'slow': 26, 'signal': 9}},
    }));
    expect(damaged.smaLength, 12);
    expect(damaged.emaLength, 14);
    expect(damaged.trendLength, 10);
    expect(damaged.trendFactor, 3);
    expect(damaged.active, [ChartStudy.macd, ChartStudy.rsi]);
    expect(damaged.parameters, isEmpty);
    expect(ChartIndicatorPreferences.decode('{broken').active, isEmpty);
    expect(ChartIndicatorPreferences.decode('{"version":99,"sma":true}').sma, isFalse);
  });

  test('queued indicator writes cannot finish in reverse order', () async {
    final writer = ChartIndicatorPreferenceWriter();
    final gate = Completer<void>();
    final started = Completer<void>();
    final writes = <String>[];
    final first = writer.save(ChartIndicatorPreferences(smaLength: 20),
      (encoded) async {
        started.complete();
        await gate.future;
        writes.add(encoded);
      });
    final second = writer.save(ChartIndicatorPreferences(smaLength: 50),
      (encoded) async { writes.add(encoded); });
    await started.future;
    expect(writes, isEmpty);
    gate.complete();
    await Future.wait([first, second]);
    expect(writes.map((s) => ChartIndicatorPreferences.decode(s).smaLength),
      [20, 50]);
    await writer.save(ChartIndicatorPreferences(),
      (_) async { throw StateError('locked'); });
    await writer.save(ChartIndicatorPreferences(smaLength: 100),
      (encoded) async { writes.add(encoded); });
    expect(ChartIndicatorPreferences.decode(writes.last).smaLength, 100);
  });

  test('custom SMA and Supertrend caches use only source prefix and actual parameters', () {
    final candles = List.generate(120, (i) {
      final p = 100 + i.toDouble();
      return TradeCandle(p, p + 2, p - 2, p);
    });
    final sma = ChartSmaCache();
    final full = sma.valuesFor(candles, 20);
    expect(full[18], isNull);
    expect(full[19], 109.5);
    expect(identical(full, sma.valuesFor(candles, 20)), isTrue);
    for (var i = 19; i < candles.length; i++) {
      expect(full[i], closeTo(ChartSma.at(candles, i, 20)!, 1e-9));
    }
    expect(sma.valuesFor(CandlePrefix(candles, 40), 20), full.take(40).toList());
    expect(sma.valuesFor(candles, 50)[19], isNull);
    final st = ChartSupertrendCache();
    final trend = st.valuesFor(candles, length: 5, factor: 2);
    expect(trend.down.take(4), everyElement(isNull));
    expect(trend.down[4], closeTo(112, 1e-9));
    expect(identical(trend, st.valuesFor(candles, length: 5, factor: 2)), isTrue);
    final prefix = st.valuesFor(CandlePrefix(candles, 40), length: 5, factor: 2);
    expect(prefix.up, trend.up.take(40).toList());
    expect(prefix.down, trend.down.take(40).toList());
    expect(st.valuesFor(candles, length: 5, factor: 3).down[4],
      closeTo(116, 1e-9));
    expect(() => ChartSupertrend.calculate(candles, factor: double.nan),
      throwsArgumentError);
  });

  test('custom indicator inputs preserve warmup, independent cache and Replay', () {
    final candles = List.generate(100, (i) {
      final p = 100 + i.toDouble();
      return TradeCandle(p, p + 2, p - 2, p);
    });
    const macd = (length: 3, slow: 5, signal: 2);
    const rsi = (length: 5, slow: 0, signal: 0);
    const atr = (length: 3, slow: 0, signal: 0);
    const dmi = (length: 4, slow: 0, signal: 7);
    final cache = ChartStudyCache();
    final m = cache.valuesFor(candles, ChartStudy.macd, parameters: macd);
    expect(m[0].values[3], isNull);
    expect(m[0].values[4], closeTo(1, 1e-9));
    expect(m[1].values[4], isNull);
    expect(m[1].values[5], closeTo(1, 1e-9));
    expect(m[2].values[5], closeTo(0, 1e-9));
    final r = cache.valuesFor(candles, ChartStudy.rsi, parameters: rsi);
    expect(r.single.values[4], isNull);
    expect(r.single.values[5], 100);
    expect(identical(m, cache.valuesFor(candles, ChartStudy.macd,
      parameters: macd)), isTrue);
    final a = cache.valuesFor(candles, ChartStudy.atr, parameters: atr);
    expect(a.single.values[1], isNull);
    expect(a.single.values[2], closeTo(4, 1e-9));
    final d = cache.valuesFor(candles, ChartStudy.dmi, parameters: dmi);
    expect(d[0].values[3], isNull);
    expect(d[0].values[4], closeTo(25, 1e-9));
    expect(d[2].values[9], isNull);
    expect(d[2].values[10], closeTo(100, 1e-9));
    final prefix = CandlePrefix(candles, 30);
    final replay = cache.valuesFor(prefix, ChartStudy.macd, parameters: macd);
    expect(replay[0].values, m[0].values.take(30).toList());
    final standard = cache.valuesFor(candles, ChartStudy.macd);
    expect(standard[0].values[4], isNull);
    expect(ChartStudy.macd.titleFor(macd), 'MACD 3/5/2');
    expect(() => ChartStudyEngine.calculate(candles, ChartStudy.macd,
      parameters: (length: 26, slow: 12, signal: 9)), throwsArgumentError);
    expect(() => ChartStudyEngine.calculate(candles, ChartStudy.rsi,
      parameters: (length: 1, slow: 0, signal: 0)), throwsArgumentError);
    expect(() => ChartStudyEngine.calculate(candles, ChartStudy.atr,
      parameters: (length: 501, slow: 0, signal: 0)), throwsArgumentError);
  });

  test('native Supertrend matches 5325 closed TradingView prices and directions', () {
    final rows = const LineSplitter().convert(File(
      'test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv')
      .readAsStringSync());
    expect(rows.length, 5336);
    final candles = <TradeCandle>[];
    final oracle = <(double?, double?)>[];
    for (final row in rows.skip(1).take(5334)) {
      final fields = row.substring(row.indexOf(',"') + 2, row.length - 1).split(',');
      expect(fields.length, 26);
      expect(fields.first, 'TVC:GOLD');
      final v = fields.skip(2).map((x) => x == 'NaN' ? null : double.parse(x)).toList();
      candles.add(TradeCandle(v[0]!, v[1]!, v[2]!, v[3]!));
      oracle.add((v[11], v[12]));
    }
    final cache = ChartSupertrendCache();
    final full = ChartSupertrend.calculate(candles);
    for (final count in [5334, 3000, 1000, 3000]) {
      final prefix = CandlePrefix(candles, count);
      final actual = cache.valuesFor(prefix);
      expect(identical(actual, cache.valuesFor(prefix)), isTrue);
      expect(actual.up, full.up.take(count).toList());
      expect(actual.down, full.down.take(count).toList());
      var compared = 0;
      for (var i = 0; i < count; i++) {
        final (price, direction) = oracle[i];
        if (i < 9 || price == null) {
          expect(actual.up[i], isNull);
          expect(actual.down[i], isNull);
          continue;
        }
        expect(direction, anyOf(-1.0, 1.0));
        final rising = direction == -1;
        expect(rising ? actual.up[i] : actual.down[i], closeTo(price, 1e-6),
          reason: 'Supertrend candle $i');
        expect(rising ? actual.down[i] : actual.up[i], isNull);
        compared++;
      }
      expect(compared, count - 9);
    }
  });

  test('Supertrend scale includes only visible finite trend segments', () {
    final candles = List.generate(100, (_) => TradeCandle(100, 102, 98, 101));
    final up = List<double?>.filled(100, null);
    final down = List<double?>.filled(100, null);
    up[59] = 10000;
    up[80] = 120;
    down[85] = 90;
    const viewport = ChartViewport(scrollBars: 10);
    final scale = ChartPriceScale.visible(candles, viewport, 300, 400,
      overlays: [up, down]);
    expect(scale.maximum, greaterThan(120));
    expect(scale.maximum, lessThan(130));
    expect(scale.minimum, lessThan(90));
    expect(scale.price(scale.y(120)), closeTo(120, 1e-9));
  });

  test('native EMA RSI ATR match 698 closed TradingView reference rows', () {
    final rows = const LineSplitter().convert(File(
      'test/fixtures/tradingview/4_5778588908598075071.csv').readAsStringSync());
    expect(rows.length, 1000);
    expect(rows.first, 'Date,Message');
    final candles = <TradeCandle>[];
    final oracle = <List<double>>[];
    for (final row in rows.skip(1).take(998)) {
      final fields = row.substring(row.indexOf(',"') + 2, row.length - 1).split(',');
      expect(fields.length, 12);
      expect(fields.first, 'TVC:GOLD');
      expect(fields[1], '60');
      final v = fields.skip(3).map(double.parse).toList();
      candles.add(TradeCandle(v[0], v[1], v[2], v[3]));
      oracle.add(v.sublist(5, 8));
    }
    final actual = [
      ChartEma.calculate(candles, 14),
      ChartStudyEngine.calculate(candles, ChartStudy.rsi).single.values,
      ChartStudyEngine.calculate(candles, ChartStudy.atr).single.values,
    ];
    for (var col = 0; col < 3; col++) {
      for (var i = 300; i < 998; i++) {
        expect(actual[col][i], closeTo(oracle[i][col], 1e-6),
          reason: 'TradingView scalar column $col, candle $i');
      }
    }
    final prefix = CandlePrefix(candles, 400);
    for (final study in [ChartStudy.rsi, ChartStudy.atr]) {
      final values = ChartStudyEngine.calculate(prefix, study).single.values;
      final full = ChartStudyEngine.calculate(candles, study).single.values;
      expect(values, full.take(400).toList());
    }
  });

  test('native MACD and DMI match all 5334 closed TradingView reference rows', () {
    final rows = const LineSplitter().convert(File(
      'test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv')
      .readAsStringSync());
    expect(rows.length, 5336);
    expect(rows.first, 'Date,Message');
    final candles = <TradeCandle>[];
    final oracle = <List<double?>>[];
    for (final row in rows.skip(1).take(5334)) {
      final fields = row.substring(row.indexOf(',"') + 2, row.length - 1).split(',');
      expect(fields.length, 26);
      expect(fields.first, 'TVC:GOLD');
      final v = fields.skip(2).map((x) => x == 'NaN' ? null : double.parse(x)).toList();
      candles.add(TradeCandle(v[0]!, v[1]!, v[2]!, v[3]!));
      oracle.add(v.sublist(5, 11));
    }
    final cache = ChartStudyCache();
    for (final count in [5334, 3000, 1000, 3000]) {
      final prefix = CandlePrefix(candles, count);
      final macd = cache.valuesFor(prefix, ChartStudy.macd);
      final dmi = cache.valuesFor(prefix, ChartStudy.dmi);
      expect(identical(macd, cache.valuesFor(prefix, ChartStudy.macd)), isTrue);
      final actual = [...macd, ...dmi];
      for (var col = 0; col < 6; col++) {
        expect(actual[col].values.length, count);
        for (var i = 0; i < count; i++) {
          final expected = oracle[i][col];
          expect(actual[col].values[i],
            expected == null ? isNull : closeTo(expected, 1e-6),
            reason: 'TradingView V2 column $col, candle $i, prefix $count');
        }
      }
    }
  });

  test('independent study domain ignores offscreen extremes', () {
    final values = List<double?>.filled(100, 2);
    values[59] = 10000;
    values[80] = 5;
    const viewport = ChartViewport(scrollBars: 10);
    final domain = ChartStudyDomain.visible(ChartStudy.macd,
      [ChartStudyLine('MACD', values, 0xFF2962FF)], viewport, 300, 100);
    expect(domain.minimum, lessThanOrEqualTo(0));
    expect(domain.maximum, greaterThan(5));
    expect(domain.maximum, lessThan(10));
  });

  testWidgets('native study panes paint on a narrow phone', (tester) async {
    final candles = List.generate(90, (i) {
      final p = 100 + i.toDouble() + (i % 7) * .5;
      return TradeCandle(p, p + 2, p - 2, p + .5);
    });
    for (final study in ChartStudy.values) {
      await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
        width: 320, height: 110, child: ChartStudyPane(
          study: study, lines: ChartStudyEngine.calculate(candles, study),
          viewport: const ChartViewport(barWidth: 10), candleCount: candles.length,
        )))));
      expect(find.byKey(const Key('chart-native-study-paint')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  test('time ruler and vertical grid follow the same source candle on pan', () {
    const viewport = ChartViewport(barWidth: 10);
    final before = ChartSourceTimeGrid.visible(
      viewport: viewport, plotWidth: 320, candleCount: 200);
    final moved = viewport.pan(deltaX: 45, plotWidth: 320, candleCount: 200);
    final after = ChartSourceTimeGrid.visible(
      viewport: moved, plotWidth: 320, candleCount: 200);
    expect(before.map((mark) => mark.index), [170, 180, 190]);
    for (final mark in before) {
      final next = after.singleWhere((item) => item.index == mark.index);
      expect(next.x - mark.x, closeTo(45, 1e-9));
    }
  });

  test('provider daily alias keeps calendar labels and never becomes intraday', () {
    final date = DateTime.utc(2027, 1, 5, 13, 17, 58);
    for (final alias in ['1D', '1d']) {
      for (final boundary in [false, true]) {
        expect(ChartSourceTimeGrid.labelForDate(
          displayed: date, timeframe: alias, rangeMode: false,
          dayBoundary: boundary), (text: '5 Jan', major: false));
        expect(ChartSourceTimeGrid.usesWeekdayLabel(
          timeframe: alias, rangeMode: false, dayBoundary: boundary,
          weekdayOnLabels: true), isFalse);
      }
    }
    expect(ChartSourceTimeGrid.labelForDate(displayed: date, timeframe: '1d',
      rangeMode: true, dayBoundary: true).text, '01:17:58 PM');
    expect(ChartSourceTimeGrid.labelForDate(displayed: date, timeframe: '1m',
      rangeMode: false, dayBoundary: false).text, '01:17 PM');
  });

  test('calendar labels and Range seconds retain their real source time', () {
    final date = DateTime.utc(2026, 12, 5, 0, 0, 7, 321);
    final daily = ChartSourceTimeGrid.labelForDate(
      displayed: date, timeframe: '1D', rangeMode: false, dayBoundary: true);
    expect(daily.text, '5 Dec');
    final monthly = ChartSourceTimeGrid.labelForDate(
      displayed: date, timeframe: '1M', rangeMode: false, dayBoundary: true);
    expect(monthly.text, 'Dec 2026');
    expect(ChartSourceTimeGrid.usesWeekdayLabel(timeframe: '1m',
      rangeMode: true, dayBoundary: true, weekdayOnLabels: true), isFalse);
    expect(ChartSourceTimeGrid.labelForDate(displayed: date, timeframe: '1m',
      rangeMode: true, dayBoundary: true).text, '12:00:07 AM');
    expect(ChartCrosshairTimeLabel.fromSource(
      utcTimestampMs: date.millisecondsSinceEpoch,
      zone: ChartTimeZone.utc, rangeMode: true), '05/12 00:00:07.321');
    final sanaaInstant = DateTime.utc(2026, 12, 8, 22, 42);
    expect(ChartTimeZone.sanaa.offsetLabelAt(sanaaInstant), 'UTC+3');
    expect(ChartCrosshairTimeLabel.fromSource(
      utcTimestampMs: sanaaInstant.millisecondsSinceEpoch,
      zone: ChartTimeZone.sanaa, rangeMode: false), '09/12 01:42');
    expect(ChartTimeZone.newYorkOffset(DateTime.utc(2026, 7, 1)).inHours, -4);
    expect(ChartTimeZone.newYorkOffset(DateTime.utc(2026, 12, 1)).inHours, -5);
  });

  test('crosshair is pinned to visible candle center, never future whitespace', () {
    const viewport = ChartViewport(barWidth: 10, scrollBars: -10);
    final x = viewport.chartX(index: 89, candleCount: 90, plotWidth: 300);
    final selection = ChartCrosshairSnap.resolve(viewport: viewport,
      touchX: x + 3, plotWidth: 300, candleCount: 90);
    expect(selection.index, 89);
    expect(selection.x, x);
    expect(ChartCrosshairSnap.resolve(viewport: viewport, touchX: 290,
      plotWidth: 300, candleCount: 90).index, isNull);
  });

  test('crosshair remaps the same source candle across resize and zoom',(){
    const v=ChartViewport(barWidth:10,scrollBars:8,rightMarginBars:3);
    final x=v.chartX(index:80,candleCount:100,plotWidth:320);
    final next=v.pinch(scale:1.5,initialFocalX:x,currentFocalX:x,
      plotWidth:320,candleCount:100);
    final remapped=ChartCrosshairSnap.remap(previous:v,next:next,
      touchX:x+2,oldWidth:320,newWidth:480,candleCount:100);
    expect(remapped,isNotNull);
    expect(next.indexAt(x:remapped!,plotWidth:480,candleCount:100),80);
    expect(ChartCrosshairSnap.remap(previous:v,next:v,touchX:x,
      oldWidth:320,newWidth:40,candleCount:100),isNull);
    expect(ChartCrosshairSnap.remap(previous:v,next:v,touchX:double.nan,
      oldWidth:320,newWidth:480,candleCount:100),isNull);
    const blank=ChartViewport(scrollBars:-10);
    expect(ChartCrosshairSnap.remap(previous:blank,next:v,touchX:319,
      oldWidth:320,newWidth:480,candleCount:100),isNull);
    expect(ChartCrosshairSnap.resolve(viewport:v,touchX:-1,
      plotWidth:320,candleCount:100).index,isNull);
    expect(ChartCrosshairSnap.resolve(viewport:v,touchX:321,
      plotWidth:320,candleCount:100).index,isNull);
  });
  test('time ruler gives major marks priority without covering inspection', () {
    final layout = ChartTimeAxisLabelLayout(plotWidth: 300, leftInset: 0);
    expect(layout.reserve(left: 200, right: 260), isTrue);
    final selected = layout.reservePrioritized([
      (centerX: 65.0, width: 60.0, major: false),
      (centerX: 102.0, width: 64.0, major: true),
      (centerX: 230.0, width: 64.0, major: true),
      (centerX: 165.0, width: 30.0, major: false),
      (centerX: 5.0, width: 30.0, major: true),
    ]);
    expect(selected, [1, 3]);
  });

  test('time labels use measured spacing and stay inside the plot', () {
    final layout = ChartTimeAxisLabelLayout(plotWidth: 300, leftInset: 0);
    expect(layout.reserveCentered(centerX: 5, width: 40), isFalse);
    expect(layout.reserveCentered(centerX: 60, width: 60), isTrue);
    expect(layout.reserveCentered(centerX: 100, width: 60), isFalse);
    expect(layout.reserveCentered(centerX: 150, width: 60), isTrue);
    expect(ChartCrosshairTimeLabel.badgeWidth(measuredTextWidth: 140,
      plotWidth: 100), 0);
    expect(ChartCrosshairTimeLabel.badgeWidth(measuredTextWidth: 90,
      plotWidth: 100), 100);
    expect(ChartCrosshairTimeLabel.badgeWidth(measuredTextWidth: 55,
      plotWidth: 65), 65);
    expect(ChartCrosshairTimeLabel.badgeWidth(measuredTextWidth: 56,
      plotWidth: 65), 0);
  });

  test('EMA is first-close seeded and respects the Replay prefix', () {
    final source = List.generate(40, (i) {
      final p = (i + 1).toDouble();
      return TradeCandle(p, p, p, p);
    });
    final ema = ChartEma.calculate(source, 3);
    expect(ema[0], 1);
    expect(ema[1], 1.5);
    expect(ema[2], 2.25);
    expect(ema[3], 3.125);
    final prefix = CandlePrefix(source, 7);
    expect(ChartEma.calculate(prefix, 3), ema.take(7).toList());
    final cache = ChartEmaCache();
    final first = cache.valuesFor(prefix, 14);
    expect(identical(first, cache.valuesFor(prefix, 14)), isTrue);
    expect(cache.valuesFor(CandlePrefix(source, 3), 14).length, 3);
    expect(cache.valuesFor(prefix, 14), first);
    expect(ChartEma.calculate(source, 0), everyElement(isNull));
  });

  test('visible EMA scale includes overlay without offscreen leakage', () {
    final candles = List.generate(100, (_) => TradeCandle(100, 102, 98, 101));
    final ema = List<double?>.filled(100, 101);
    ema[59] = 10000;
    ema[80] = 120;
    const viewport = ChartViewport(scrollBars: 10);
    final scale = ChartPriceScale.visible(candles, viewport, 300, 400,
      emaValues: ema);
    expect(scale.maximum, greaterThan(120));
    expect(scale.maximum, lessThan(130));
    expect(scale.price(scale.y(120)), closeTo(120, 1e-9));
  });

  test('autoscale excludes padded offscreen candle cells', () {
    const viewport = ChartViewport(barWidth: 10, scrollBars: 10);
    expect(viewport.visibleIndices(plotWidth: 300, candleCount: 100),
        (58, 92));
    expect(viewport.visibleIndices(
        plotWidth: 300, candleCount: 100, overdraw: 0), (60, 90));
    final candles = List.generate(100, (i) =>
        i == 59 || i == 90
            ? TradeCandle(100, 10000, 1, 100)
            : TradeCandle(100, 102, 98, 101));
    final scale = ChartPriceScale.visible(candles, viewport, 300, 400);
    expect(scale.maximum, lessThan(103));
    expect(scale.minimum, greaterThan(97));
    expect(viewport.visibleIndices(plotWidth: double.nan, candleCount: 100),
        (0, 0));
  });

  test('pinch immediately reverses at both zoom limits', () {
    for (final zoomIn in [true, false]) {
      final gesture = ChartTouchGesture();
      var viewport = const ChartViewport(barWidth: 10, scrollBars: 30);
      void update(double scale) {
        viewport = gesture.update(viewport: viewport, pointerCount: 2,
          focalX: 150, scale: scale, deltaX: 0,
          plotWidth: 300, candleCount: 1000);
      }
      update(1);
      update(zoomIn ? 100 : .01);
      expect(viewport.barWidth, zoomIn
          ? ChartViewport.maxBarWidth : ChartViewport.minBarWidth);
      update(zoomIn ? 90 : .011);
      expect(viewport.barWidth, zoomIn
          ? lessThan(ChartViewport.maxBarWidth)
          : greaterThan(ChartViewport.minBarWidth));
    }
  });

  test('clamped drag does not accumulate imaginary momentum', () {
    final gesture = ChartTouchGesture();
    const viewport = ChartViewport(scrollBars: 99);
    final result = gesture.update(viewport: viewport, pointerCount: 1,
        focalX: 150, scale: 1, deltaX: 100,
        plotWidth: 300, candleCount: 100);
    expect(result, viewport);
    expect(gesture.horizontalTravel, 0);
  });

  test('SMA12 has full-window warmup and stable causal values', () {
    final candles = List.generate(25, (i) {
      final p = i.toDouble() + 1;
      return TradeCandle(p, p, p, p);
    });
    expect(ChartSma.at(candles, 10, 12), isNull);
    expect(ChartSma.at(candles, 11, 12), 6.5);
    expect(ChartSma.at(candles, 12, 12), 7.5);
    expect(ChartSma.at(candles, 24, 12), 19.5);
    final prefix = candles.take(13).toList();
    expect(ChartSma.at(prefix, 12, 12), ChartSma.at(candles, 12, 12));
    expect(ChartSma.at(prefix, 13, 12), isNull);
  });

  test('a left drag creates right-side whitespace and centers the last bar', () {
    const initial = ChartViewport();
    final next = initial.pan(deltaX: -150, plotWidth: 300, candleCount: 90);
    expect(next.scrollBars, -15);
    final x = next.chartX(index: 89, candleCount: 90, plotWidth: 300);
    expect(x, closeTo(145, .01));
    expect(next.futurePaddingBars, 15);
  });

  test('a right drag removes whitespace then visits older bars', () {
    const initial = ChartViewport(scrollBars: -12);
    final latest = initial.pan(deltaX: 120, plotWidth: 300, candleCount: 90);
    expect(latest.scrollBars, closeTo(0, .001));
    final older = latest.pan(deltaX: 45, plotWidth: 300, candleCount: 90);
    expect(older.scrollBars, closeTo(4.5, .001));
  });

  test('pinch keeps the same price bar under the anchor point', () {
    const initial = ChartViewport(scrollBars: 3);
    final index = 75;
    final oldX = initial.chartX(index: index, candleCount: 90, plotWidth: 300);
    final after = initial.pinch(
      scale: 2,
      initialFocalX: oldX,
      currentFocalX: oldX,
      plotWidth: 300,
      candleCount: 90,
    );
    expect(after.barWidth, 20);
    final newX = after.chartX(index: index, candleCount: 90, plotWidth: 300);
    expect(newX, closeTo(oldX, .001));
  });

  test('scrolling and zooming stay within documented bounds', () {
    const initial = ChartViewport();
    final maxFuture = initial.pan(
      deltaX: -100000, plotWidth: 300, candleCount: 90);
    expect(maxFuture.scrollBars, closeTo(-20.4, .001));
    final maxHistory = initial.pan(
      deltaX: 100000, plotWidth: 300, candleCount: 90);
    expect(maxHistory.scrollBars, 89);
    final zoomed = initial.pinch(
      scale: 100, initialFocalX: 150, currentFocalX: 150,
      plotWidth: 300, candleCount: 90);
    expect(zoomed.barWidth, 30);
  });

  test('narrow maximum zoom and future pan cannot put all real candles out of view', () {
    const plotWidth = 259.0;
    const count = 120;
    const initial = ChartViewport(barWidth: ChartViewport.maxBarWidth,
      rightMarginBars: 10);
    final latest = initial.jumpToLatest();
    final dragged = latest.pan(deltaX: -3000, plotWidth: plotWidth, candleCount: count);
    expect(latest.chartX(index: count - 1, candleCount: count, plotWidth: plotWidth),
      greaterThan(plotWidth * .4), reason: 'Default live view is not mostly blank');
    for (final viewport in [latest, dragged]) {
      expect(viewport.rightMarginBars, 10, reason: 'The saved margin is not changed');
      final range = viewport.visibleIndices(plotWidth: plotWidth, candleCount: count,
        overdraw: 0);
      expect(range.$2, count);
      expect(range.$2 - range.$1, greaterThanOrEqualTo(3));
      final x = viewport.chartX(index: count - 1, candleCount: count, plotWidth: plotWidth);
      expect(x, inInclusiveRange(0.0, plotWidth));
      expect(viewport.indexAt(x: x, plotWidth: plotWidth, candleCount: count), count - 1);
    }
  });

  test('pinch anchors the same source candle when effective right padding shrinks', () {
    const plotWidth = 259.0;
    const count = 120;
    const source = 103;
    const initial = ChartViewport(barWidth: 10, rightMarginBars: 10, scrollBars: 18);
    final x = initial.chartX(index: source, candleCount: count, plotWidth: plotWidth);
    final zoomed = initial.pinch(scale: 3, initialFocalX: x, currentFocalX: x,
      plotWidth: plotWidth, candleCount: count);
    expect(zoomed.barWidth, ChartViewport.maxBarWidth);
    expect(zoomed.chartX(index: source, candleCount: count, plotWidth: plotWidth),
      closeTo(x, 1e-7));
    expect(zoomed.indexAt(x: x, plotWidth: plotWidth, candleCount: count), source);
  });

  test('resizing a scrolled chart holds its time center without changing zoom', () {
    const before = ChartViewport(barWidth: 10, scrollBars: 30, rightMarginBars: 10);
    const oldWidth = 329.0, newWidth = 259.0, count = 120;
    final index = before.indexAt(x: oldWidth / 2, plotWidth: oldWidth, candleCount: count)!;
    final offset = before.chartX(index: index, candleCount: count,
      plotWidth: oldWidth) - oldWidth / 2;
    final next = before.resized(oldWidth: oldWidth, newWidth: newWidth, candleCount: count);
    expect(next.indexAt(x: newWidth / 2, plotWidth: newWidth, candleCount: count), index);
    expect(next.chartX(index: index, candleCount: count, plotWidth: newWidth) - newWidth / 2,
      closeTo(offset, 1e-8));
    expect(next.barWidth, before.barWidth);
    expect(next.resized(oldWidth: newWidth, newWidth: oldWidth, candleCount: count).scrollBars,
      closeTo(before.scrollBars, 1e-8));
    final live = before.jumpToLatest();
    expect(live.resized(oldWidth: oldWidth, newWidth: newWidth, candleCount: count), same(live));
  });

  test('an inspected candle retains its relative x even when resized padding changes', () {
    const before = ChartViewport(barWidth: 30, scrollBars: 10, rightMarginBars: 10);
    const oldWidth = 329.0, newWidth = 259.0, count = 120, index = 110;
    final fraction = before.chartX(index: index, candleCount: count, plotWidth: oldWidth) / oldWidth;
    expect(fraction, inInclusiveRange(0.0, 1.0));
    final next = before.resized(oldWidth: oldWidth, newWidth: newWidth, candleCount: count,
      inspectedIndex: index);
    final x = next.chartX(index: index, candleCount: count, plotWidth: newWidth);
    expect(x / newWidth, closeTo(fraction, 1e-8));
    expect(next.indexAt(x: x, plotWidth: newWidth, candleCount: count), index);
  });

  test('right margin preserves a historical range and an inspected live candle', () {
    const plot = 259.0, count = 120;
    const historical = ChartViewport(barWidth: 30, scrollBars: 23, rightMarginBars: 10);
    final changed = historical.withAdjustedRightMargin(18,
      plotWidth: plot, candleCount: count);
    expect(changed.rightMarginBars, 18);
    expect(changed.barWidth, historical.barWidth);
    expect(changed.visibleIndices(plotWidth: plot, candleCount: count),
      historical.visibleIndices(plotWidth: plot, candleCount: count));
    for (final index in [90, 93, 95]) {
      expect(changed.chartX(index: index, candleCount: count, plotWidth: plot),
        closeTo(historical.chartX(index: index, candleCount: count, plotWidth: plot), 1e-8));
    }
    final live = const ChartViewport(rightMarginBars: 10);
    final free = live.withAdjustedRightMargin(12, plotWidth: plot, candleCount: count);
    expect(free.scrollBars, 0);
    expect(free.chartX(index: count - 1, candleCount: count, plotWidth: plot),
      live.chartX(index: count - 1, candleCount: count, plotWidth: plot) - 20);
    final inspected = live.withAdjustedRightMargin(12, plotWidth: plot,
      candleCount: count, preserveInspection: true);
    expect(inspected.chartX(index: count - 1, candleCount: count, plotWidth: plot),
      live.chartX(index: count - 1, candleCount: count, plotWidth: plot));
    expect(live.withAdjustedRightMargin(double.nan, plotWidth: plot,
      candleCount: count), same(live));
  });

  test('time-scale reset distinguishes history, live edge, and deliberate gap', () {
    const plot = 259.0, count = 120;
    const before = ChartViewport(barWidth: 30, scrollBars: 26, rightMarginBars: 10);
    final selected = before.indexAt(x: plot / 2, plotWidth: plot, candleCount: count);
    final reset = before.resetTimeScale(plotWidth: plot, candleCount: count);
    expect(reset.indexAt(x: plot / 2, plotWidth: plot, candleCount: count), selected);
    expect(reset.barWidth, ChartViewport.defaultBarWidth);
    expect(reset.rightMarginBars, before.rightMarginBars);
    expect(reset.resetTimeScale(plotWidth: plot, candleCount: count), same(reset));
    final live = before.jumpToLatest().resetTimeScale(plotWidth: plot, candleCount: count);
    expect(live.scrollBars, 0);
    expect(live.afterAppending(1), same(live));
    const gap = ChartViewport(barWidth: 25, scrollBars: -2, rightMarginBars: 10);
    expect(gap.resetTimeScale(plotWidth: plot, candleCount: count).scrollBars, -2);
  });

  test('historical Range regrouping keeps the same BID bar at the same x', () {
    const before = ChartViewport(barWidth: 12, scrollBars: 28.75);
    const plotWidth = 360.0;
    const oldCount = 120;
    const oldAnchor = 90;
    const newCount = 175;
    const newAnchor = 141;
    final oldX = before.chartX(
        index: oldAnchor, candleCount: oldCount, plotWidth: plotWidth);
    final restored = before.remapHistoricalAnchor(
      oldCount: oldCount, oldIndex: oldAnchor,
      newCount: newCount, newIndex: newAnchor,
    );
    expect(restored.barWidth, before.barWidth);
    expect(restored.chartX(
        index: newAnchor, candleCount: newCount, plotWidth: plotWidth),
        closeTo(oldX, .000001));
  });

  test('historical anchor remap does not disturb future whitespace', () {
    const preview = ChartViewport(barWidth: 10, scrollBars: -8);
    final restored = preview.remapHistoricalAnchor(
      oldCount: 40, oldIndex: 30,
      newCount: 120, newIndex: 110,
    );
    expect(restored, preview);
  });

  test('closed candles keep the same historical bar at the same x', () {
    const viewport = ChartViewport(barWidth: 12, scrollBars: 18.5);
    final originalX = viewport.chartX(
        index: 75, candleCount: 100, plotWidth: 360);
    final appended = viewport.afterAppending(3);
    expect(appended.barWidth, 12);
    expect(appended.chartX(index: 75, candleCount: 103, plotWidth: 360),
        closeTo(originalX, .000001));
  });

  test('closed candles preserve intentional right-side chart whitespace', () {
    const viewport = ChartViewport(barWidth: 10, scrollBars: -9);
    final originalX = viewport.chartX(
        index: 99, candleCount: 100, plotWidth: 300);
    final appended = viewport.afterAppending(2);
    expect(appended.scrollBars, -7);
    expect(appended.chartX(index: 99, candleCount: 102, plotWidth: 300),
        closeTo(originalX, .000001));
  });

  test('closed candles follow latest only at the live edge', () {
    const viewport = ChartViewport(barWidth: 10);
    expect(identical(viewport.afterAppending(2), viewport), isTrue);
    expect(identical(viewport.afterAppending(0), viewport), isTrue);
  });

  test('visible subset never exceeds the known past candles', () {
    const viewport = ChartViewport(scrollBars: 11);
    final (start, end) = viewport.visibleIndices(
      plotWidth: 300, candleCount: 50);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, lessThanOrEqualTo(50));
    expect(start, lessThan(end));
  });

  test('a drawing stays on its market price when the viewport zooms', () {
    final candles = List<TradeCandle>.generate(100, (i) =>
        TradeCandle(100.0 + i, 101.0 + i, 99.0 + i, 100.5 + i));
    const viewport = ChartViewport();
    final scale = ChartPriceScale.visible(candles, viewport, 300, 400);
    const savedLevelPrice = 188.25;
    expect(scale.price(scale.y(savedLevelPrice)), closeTo(savedLevelPrice, 1e-9));
    final zoomed = viewport.pinch(scale: 2, initialFocalX: 150,
        currentFocalX: 150, plotWidth: 300, candleCount: 100);
    final scaleAfterZoom = ChartPriceScale.visible(candles, zoomed, 300, 400);
    expect(scaleAfterZoom.price(scaleAfterZoom.y(savedLevelPrice)),
        closeTo(savedLevelPrice, 1e-9));
  });

  test('touch coordinates resolve actual candles, not future whitespace', () {
    const viewport = ChartViewport(scrollBars: -15);
    final x = viewport.chartX(index: 89, candleCount: 90, plotWidth: 300);
    expect(viewport.indexAt(x: x, plotWidth: 300, candleCount: 90), 89);
    expect(viewport.indexAt(x: 290, plotWidth: 300, candleCount: 90),
        isNull);
    expect(viewport.indexAt(x: -1, plotWidth: 300, candleCount: 90),
        isNull);
  });

  test('second finger rebases pinch after an existing one-finger pan', () {
    final gesture = ChartTouchGesture();
    const width = 300.0;
    const candles = 100;
    ChartViewport update(ChartViewport viewport,
        {required int pointers, required double focal,
        required double scale, required double dx}) =>
      gesture.update(
        viewport: viewport, pointerCount: pointers, focalX: focal,
        scale: scale, deltaX: dx, plotWidth: width, candleCount: candles);

    const original = ChartViewport();
    final panned = update(original,
        pointers: 1, focal: 150, scale: 1, dx: 80);
    expect(panned.scrollBars, 8);
    const selected = 80;
    final xBefore = panned.chartX(
        index: selected, candleCount: candles, plotWidth: width);
    final secondFinger = update(panned,
        pointers: 2, focal: xBefore, scale: 1.2, dx: -40);
    expect(secondFinger, panned,
        reason: 'touching with a second finger must not jump the chart');
    expect(gesture.ignoredPointerTransition, isTrue);
    final zoomed = update(secondFinger,
        pointers: 2, focal: xBefore + 20, scale: 2.4, dx: 20);
    expect(zoomed.barWidth, 20);
    expect(zoomed.chartX(
        index: selected, candleCount: candles, plotWidth: width),
        closeTo(xBefore + 20, .000001));
    expect(gesture.hadMultiTouch, isTrue);

    final lifted = update(zoomed,
        pointers: 1, focal: 25, scale: 2.4, dx: -180);
    expect(lifted, zoomed,
        reason: 'centroid shift on finger lift must not move chart');
    expect(gesture.ignoredPointerTransition, isTrue);
    final resumed = update(lifted,
        pointers: 1, focal: 20, scale: 2.4, dx: -30);
    expect(resumed.scrollBars, lessThan(lifted.scrollBars));
  });

  test('tiny one-finger jitter is not a valid inertial chart fling', () {
    final gesture = ChartTouchGesture();
    var viewport = const ChartViewport();
    viewport = gesture.update(
      viewport: viewport, pointerCount: 1, focalX: 151,
      scale: 1, deltaX: 1, plotWidth: 300, candleCount: 50);
    expect(viewport.scrollBars, closeTo(.1, .0001));
    expect(gesture.horizontalTravel, 1);
    expect(chartShouldFling(
      horizontalVelocity: 4000, horizontalTravel: gesture.horizontalTravel,
      candleCount: 50, multiTouch: gesture.hadMultiTouch,
      editingDrawing: false, reducedMotion: false), isFalse);
  });

  test('momentum is limited to deliberate one-finger chart pans', () {
    bool eligible(double speed, {int count = 100, bool pinch = false,
        bool draw = false, bool reduce = false,
        double travel = 100}) => chartShouldFling(
          horizontalVelocity: speed,
          horizontalTravel: travel,
          candleCount: count,
          multiTouch: pinch,
          editingDrawing: draw,
          reducedMotion: reduce,
        );
    expect(eligible(1200), isTrue);
    expect(eligible(-1200), isTrue);
    expect(eligible(150), isFalse);
    expect(eligible(1500, travel: 4), isFalse);
    expect(eligible(1500, travel: 14), isTrue);
    expect(eligible(1500, travel: double.nan), isFalse);
    expect(eligible(double.nan), isFalse);
    expect(eligible(double.infinity), isFalse);
    expect(eligible(800, count: 1), isFalse);
    expect(eligible(800, pinch: true), isFalse);
    expect(eligible(800, draw: true), isFalse);
    expect(eligible(800, reduce: true), isFalse);
  });

  test('momentum displacement preserves direction and viewport bounds', () {
    const viewport = ChartViewport(barWidth: 10, scrollBars: 30);
    final right = viewport.pan(deltaX: 42, plotWidth: 300, candleCount: 200);
    final left = viewport.pan(deltaX: -42, plotWidth: 300, candleCount: 200);
    expect(right.scrollBars, greaterThan(viewport.scrollBars));
    expect(left.scrollBars, lessThan(viewport.scrollBars));
    final nearEnd = const ChartViewport(scrollBars: 199).pan(
        deltaX: 5000, plotWidth: 300, candleCount: 200);
    expect(nearEnd.scrollBars, lessThanOrEqualTo(199));
  });
}
