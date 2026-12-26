import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  const scope = (provider: 'BINANCE_SPOT', symbol: 'BTCUSDT', timeframe: '5m');
  const width = 300.0;
  final times =
      List.generate(130, (i) => 1710000000000 + i * (i < 85 ? 300000 : 600000));
  const view = ChartViewport(barWidth: 17, scrollBars: 26);

  test(
      'same UTC anchor survives reindexing, without nearest substitute or clamp',
      () {
    final saved = PineViewportBookmark.capture(view, times, width)!;
    final later = [
      ...times.skip(6),
      times.last + 300000,
      times.last + 600000,
    ];
    final decoded = PineViewportBookmark.decode(scope, saved.encode(scope));
    final restored = decoded.resolve(const ChartViewport(), later, width)!;
    final i = later.indexOf(saved.openUtcMs);
    expect(i, isNot(times.indexOf(saved.openUtcMs)));
    expect(restored.barWidth, 17);
    expect(
        restored.chartX(index: i, candleCount: later.length, plotWidth: width),
        closeTo(saved.xFraction * width, 1e-6));
    expect(
        decoded.resolve(const ChartViewport(),
            later.where((t) => t != saved.openUtcMs).toList(), width),
        isNull);
    final forced = jsonDecode(saved.encode(scope)) as Map;
    forced['xFraction'] = 0;
    final unreachable = PineViewportBookmark.decode(scope, jsonEncode(forced));
    expect(
        unreachable.resolve(
            const ChartViewport(), later.take(i + 1).toList(), width),
        isNull);
  });

  test('v2 restores exact manual raw bounds at a new height and auto stays auto', () {
    const original = ChartPriceScale(91.875, 137.40625, 600,
        logarithmic: true, inverted: true);
    final price = PineViewportPriceBookmark.capture(
        logarithmic: true, inverted: true, manual: original);
    final saved = PineViewportBookmark.capture(view, times, width, priceAxis: price)!;
    final decoded = PineViewportBookmark.decode(scope, saved.encode(scope));
    final restored = decoded.priceAxis!.manualScale(300)!;
    expect(restored.minimum, original.minimum);
    expect(restored.maximum, original.maximum);
    expect(restored.usesLogarithmic, isTrue);
    expect(restored.inverted, isTrue);
    expect(restored.height, 300);
    expect(restored.y(105), closeTo(original.y(105) / 2, 1e-9));
    expect(restored.price(restored.y(105)), closeTo(105, 1e-9));

    final automatic = PineViewportBookmark.capture(view, times, width,
        priceAxis: PineViewportPriceBookmark.capture(
            logarithmic: false, inverted: true))!;
    final auto = PineViewportBookmark.decode(scope, automatic.encode(scope)).priceAxis!;
    expect(auto.inverted, isTrue);
    expect(auto.logarithmic, isFalse);
    expect(auto.manualScale(300), isNull);

    final legacy = PineViewportBookmark.capture(view, times, width)!;
    expect(PineViewportBookmark.decode(scope, legacy.encode(scope)).priceAxis, isNull);
  });

  test('v2 rejects malformed or impossible transforms atomically', () {
    final auto = PineViewportPriceBookmark.capture(
        logarithmic: true, inverted: false);
    final saved = PineViewportBookmark.capture(view, times, width, priceAxis: auto)!;
    final raw = jsonDecode(saved.encode(scope)) as Map;
    for (final invalid in [
      null,
      {'logarithmic': 'true', 'inverted': false},
      {'logarithmic': false, 'inverted': false, 'minimum': 4},
      {'logarithmic': true, 'inverted': false, 'minimum': 0, 'maximum': 40},
      {'logarithmic': false, 'inverted': false, 'minimum': 40, 'maximum': 40},
      {'logarithmic': false, 'inverted': true, 'minimum': 40, 'maximum': 30},
      {'logarithmic': false, 'inverted': false, 'minimum': -1e308, 'maximum': 1e308},
      {'logarithmic': true, 'inverted': false, 'height': 800},
      {'logarithmic': true, 'inverted': false, 'referencePrice': 50000},
    ]) {
      final tampered = jsonEncode({...raw, 'priceAxis': invalid});
      expect(() => PineViewportBookmark.decode(scope, tampered), throwsFormatException);
    }
    expect(() => PineViewportBookmark.decode(scope, ' ' * 513), throwsFormatException);
  });

  test(
      'bounded scope rejects other venue, ticker, timeframe and untrusted fields',
      () {
    final saved = PineViewportBookmark.capture(view, times, width)!;
    final raw = saved.encode(scope);
    expect(
        (jsonDecode(raw) as Map).keys,
        unorderedEquals([
          'version',
          'scope',
          'openUtcMs',
          'spacing',
          'xFraction',
        ]));
    for (final other in [
      (provider: 'CTRADER', symbol: scope.symbol, timeframe: scope.timeframe),
      (provider: scope.provider, symbol: 'ETHUSDT', timeframe: scope.timeframe),
      (provider: scope.provider, symbol: scope.symbol, timeframe: '15m'),
    ]) {
      expect(
          () => PineViewportBookmark.decode(other, raw), throwsFormatException);
    }
    for (final (key, value) in [
      ('version', 2),
      ('spacing', 40),
      ('xFraction', -1),
      ('openUtcMs', 253402300800000),
      ('replayCursor', 10000),
    ]) {
      final tampered = jsonDecode(raw) as Map;
      tampered[key] = value;
      expect(() => PineViewportBookmark.decode(scope, jsonEncode(tampered)),
          throwsFormatException);
    }
    expect(() => PineViewportBookmark.decode(scope, ' ' * 321),
        throwsFormatException);
  });
}
