import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

PineChartFrame project(
  Iterable<PineChartCandle> revealed, {
  required int cursor,
  required int close,
  double width = 20,
}) => PineChartFrame.projectReplayFrame(
  reply: <String, Object?>{
    'version': 1,
    'ok': true,
    'generation': 3,
    'cursor': cursor,
    'frame': <String, Object?>{
      'cursor': cursor,
      'time_close': close,
      'scripts': <Object?>[
        <Object?>[
          'a',
          <String, Object?>{
            'bar_index': cursor - 1,
            'confirmed': true,
            'plots': <Object?>[],
          },
          null,
        ],
      ],
    },
    'drawings': <String, Object?>{
      'a': <Object?>[
        <String, Object?>{
          'kind': 'line',
          'id': 1,
          'xloc': 'xloc.bar_time',
          'x1': 0,
          'x2': 60000,
          'y1': 115,
          'y2': 115,
          'width': 4,
          'style': 'line.style_solid',
          'color': '#FF0000',
        },
      ],
    },
  },
  expectedGeneration: 3,
  scriptKey: 'a',
  revealed: revealed,
  viewport: ChartViewport(barWidth: width),
  priceScale: const ChartPriceScale(100, 120, 80),
  plotWidth: 100,
);

void main() {
  const candle = TradeCandle(105, 120, 100, 115, sourceVolume: 1);
  const two = [
    PineChartCandle(candle, 0, 60000),
    PineChartCandle(candle, 60000, 120000),
  ];
  test('prepared chart prefix reuses one scan and preserves geometry', () {
    var read = 0;
    Iterable<PineChartCandle> supplied() sync* {
      for (final candle in two) {
        read += 1;
        yield candle;
      }
    }

    final frozen = PineChartPrefix.freeze(supplied());
    expect(read, two.length);
    expect(PineChartPrefix.freeze(frozen), same(frozen));
    for (final width in [8.0, 20.0, 42.0]) {
      final original = project(two, cursor: 2, close: 120000, width: width);
      final cached = project(frozen, cursor: 2, close: 120000, width: width);
      expect(cached.unmappedDrawingIds, original.unmappedDrawingIds);
      expect(cached.drawings.single.x1, original.drawings.single.x1);
      expect(cached.drawings.single.x2, original.drawings.single.x2);
      expect(cached.drawings.single.y1, original.drawings.single.y1);
    }
    expect(read, two.length);
  });

  test('rewound prefix never resolves a later drawing timestamp', () {
    final caller = two.toList();
    final rewind = PineChartPrefix.freeze(caller.take(1));
    caller[0] = const PineChartCandle(candle, 180000, 240000);
    final output = project(rewind, cursor: 1, close: 60000);
    expect(output.drawings, isEmpty);
    expect(output.unmappedDrawingIds, [1]);
    expect(
      () => project(rewind, cursor: 2, close: 120000),
      throwsFormatException,
    );
    expect(
      () => PineChartPrefix.freeze([
        const PineChartCandle(candle, 0, 60000, confirmed: false),
        two[1],
      ]),
      throwsFormatException,
    );
    expect(() => PineChartPrefix.freeze(two.reversed), throwsFormatException);
  });
}
