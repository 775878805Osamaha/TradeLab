import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _rows = [PineChartCandle(TradeCandle(105, 120, 100, 115), 0, 60000)];

void main() {
  test(
    'Replay projects evaluated Pine color and keeps indistinguishable defaults',
    () {
      final frame = PineChartFrame.projectReplayFrame(
        reply: <String, Object?>{
          'ok': true,
          'version': 1,
          'generation': 1,
          'cursor': 1,
          'frame': <String, Object?>{
            'cursor': 1,
            'time_close': 60000,
            'scripts': <Object?>[
              <Object?>[
                'a',
                <String, Object?>{
                  'bar_index': 0,
                  'confirmed': true,
                  'plots': <Object?>[
                    <Object?>['A', 112],
                    <Object?>['Hidden', 111],
                    <Object?>['Duplicate', 110],
                    <Object?>['Duplicate', 110],
                  ],
                  'visuals': <Object?>[
                    _plotVisual('A', 112, <String, Object?>{
                      'r': 245,
                      'g': 0,
                      'b': 210,
                      'a': 128,
                    }),
                    _plotVisual('Hidden', 111, null),
                    _plotVisual('Duplicate', 110, '#ff0000'),
                  ],
                },
                null,
              ],
            ],
          },
          'drawings': <String, Object?>{'a': <Object?>[]},
        },
        expectedGeneration: 1,
        scriptKey: 'a',
        revealed: _rows,
        viewport: const ChartViewport(barWidth: 10),
        priceScale: const ChartPriceScale(100, 120, 80),
        plotWidth: 100,
      );
      expect(frame.plots.map((p) => p.argb), [
        0x80f500d2,
        null,
        pinePreviewDefaultPlotArgb,
        pinePreviewDefaultPlotArgb,
      ]);
    },
  );

  for (final volume in <double?>[null, 12]) {
    testWidgets('bounded market chart protects OHLC, volume=$volume', (
      tester,
    ) async {
      final candles = [
        PineChartCandle(
          TradeCandle(105, 120, 100, 115, sourceVolume: volume),
          0,
          60000,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 320,
              height: 400,
              child: PineWorkspaceChart(
                lanes: const [],
                historicalCandles: candles,
                fillAvailableSpace: true,
                navigationWitness: true,
                fullWitnessLabel: 'SYNTH:QA · 1m',
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final painter = paints
          .map((p) => p.painter)
          .whereType<PineWorkspaceCandlePainter>()
          .single;
      final y = painter.scale.prepareYForFrame();
      // Compact OHLC has a 51px band before the optional volume row. Both
      // layouts must leave at least 4px of extra breathing space above wicks.
      final bandPlusGap = volume == null ? 55.0 : 70.0;
      expect(y(120), greaterThanOrEqualTo(bandPlusGap - 1e-9));
      expect(y(100), lessThan(painter.scale.height));
      expect(
        tester.getSize(find.byType(PineWorkspaceChart)),
        const Size(320, 400),
      );
    });
  }
}

List<Object?> _plotVisual(String title, int value, Object? color) => [
  'plot',
  <Object?>[
    <Object?>['title', title],
    <Object?>['series', value],
    <Object?>['color', color],
  ],
];
