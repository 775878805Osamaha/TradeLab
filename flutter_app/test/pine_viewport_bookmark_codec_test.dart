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
