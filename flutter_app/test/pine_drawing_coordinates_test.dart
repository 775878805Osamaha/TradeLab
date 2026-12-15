import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  final starts = [
    DateTime.utc(2025, 2, 28, 10, 2, 0, 15).millisecondsSinceEpoch,
    DateTime.utc(2025, 2, 28, 10, 17).millisecondsSinceEpoch,
    DateTime.utc(2025, 2, 28, 11).millisecondsSinceEpoch,
  ];
  test(
      'exact UTC, millisecond and Arabic price input resolves only revealed opens',
      () {
    expect(PineDrawingMarketCoordinates.utcLabel(starts.first),
        '2025-02-28 10:02:00.015');
    expect(
        PineDrawingMarketCoordinates.parse(
            '٢٠٢٥-٠٢-٢٨ ١٠:٠٢:٠٠.٠١٥', '١٢٣٫٤٥٦٧٨٩', starts),
        (openUtcMs: starts.first, price: 123.456789));
    expect(
        PineDrawingMarketCoordinates.candleIndex(
            '2025-02-28T10:17:00Z', starts),
        1);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-28 10:07:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-29 10:17:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-28 10:16:60', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex(
            '2025-02-28T10:17:00+03:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.parse(
            '2025-02-28 10:17:00', 'Infinity', starts),
        isNull);
  });

  test(
      'scope revalidation preserves shape constraints and rejects unrevealed anchors',
      () {
    final a = (openUtcMs: starts[0], price: 105.125);
    final b = (openUtcMs: starts[2], price: 111.875);
    final pair = (first: a, last: b);
    bool valid(PineWitnessDrawingKind kind, PineMarketCoordinatePair coords,
            List<int> visible, {bool logarithmic = false}) =>
        PineDrawingMarketCoordinates.valid(kind, coords, visible,
            logarithmic: logarithmic);
    expect(valid(PineWitnessDrawingKind.trend, pair, starts), isTrue);
    expect(
        valid(PineWitnessDrawingKind.timeRange, pair, starts.take(2).toList()),
        isFalse);
    expect(
        valid(PineWitnessDrawingKind.positionScenario, pair, starts), isFalse);
    expect(
        valid(PineWitnessDrawingKind.timeRange,
            (first: a, last: (openUtcMs: starts[0], price: 109)), starts),
        isFalse);
    expect(
        valid(PineWitnessDrawingKind.priceRange,
            (first: a, last: (openUtcMs: starts[2], price: a.price)), starts),
        isFalse);
    final negative = (first: a, last: (openUtcMs: starts[2], price: -2.0));
    expect(valid(PineWitnessDrawingKind.trend, negative, starts), isTrue);
    expect(
        valid(PineWitnessDrawingKind.trend, negative, starts,
            logarithmic: true),
        isFalse);
  });
  test(
      'accepted exact edits keep v1 candle prices and style without a new format',
      () {
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    final first = (openUtcMs: starts.first, price: 105.1256789);
    final last = (openUtcMs: starts.last, price: 110.8754321);
    final initial = PineWitnessTrend(first, last,
        kind: PineWitnessDrawingKind.ray,
        palette: 2,
        pattern: PineWitnessLinePattern.dashed);
    final changed =
        initial.copyWith(first: (openUtcMs: starts[1], price: 102.123456789));
    final restored = PineDrawingShelfCodec.decode(scope,
            PineDrawingShelfCodec.encode(scope, [changed], starts), starts)
        .single;
    expect(restored.first, changed.first);
    expect(restored.last, last);
    expect(restored.palette, initial.palette);
    expect(restored.pattern, initial.pattern);
  });
}
