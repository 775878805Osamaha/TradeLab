import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

Map<String, Object?> tick(int i, int time) => <String, Object?>{
  'time': time,
  'time_close': time + 60000,
  'tick': <String, Object?>{
    'bar_index': i,
    'confirmed': true,
    'plots': <Object?>[],
  },
};

void main() {
  testWidgets(
    'opt-in overlay paints actual projected geometry and passes taps',
    (tester) async {
      final result = PineResult.fromWire(<String, Object?>{
        'version': 1,
        'ok': true,
        'output_sha256': '0' * 64,
        'source_sha256': '1' * 64,
        'cursor': <String, Object?>{
          'mode': 'historical',
          'updates': 2,
          'bar_index': 1,
          'confirmed': true,
          'last_committed_open_ms': 60000,
        },
        'timing': <String, Object?>{},
        'events': <Object?>[tick(0, 0), tick(1, 60000)],
        'drawings': <String, Object?>{
          'visible': <Object?>[
            <String, Object?>{
              'kind': 'line',
              'id': 1,
              'xloc': 'xloc.bar_index',
              'x1': 0,
              'x2': 1,
              'y1': 115,
              'y2': 115,
              'width': 4,
              'style': 'line.style_solid',
              'color': '#FF0000',
            },
            <String, Object?>{
              'kind': 'box',
              'id': 2,
              'xloc': 'xloc.bar_time',
              'left': 0,
              'right': 60000,
              'top': 110,
              'bottom': 102,
              'border_width': 0,
              'bgcolor': '#0000FF80',
            },
          ],
          'retained_trace': <Object?>[],
        },
      }, expectedMode: PineMode.historical);
      const bar = TradeCandle(105, 120, 100, 115, sourceVolume: 1);
      final frame = PineChartFrame.project(
        result: result,
        revealed: const [
          PineChartCandle(bar, 0, 60000),
          PineChartCandle(bar, 60000, 120000),
        ],
        viewport: const ChartViewport(barWidth: 20),
        priceScale: const ChartPriceScale(100, 120, 80),
        plotWidth: 100,
      );
      final boundary = GlobalKey();
      var taps = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 100,
              height: 80,
              child: RepaintBoundary(
                key: boundary,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      onTap: () => taps++,
                      child: const ColoredBox(color: Colors.white),
                    ),
                    PineChartOverlay(frame: frame),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tapAt(tester.getCenter(find.byType(PineChartOverlay)));
      expect(taps, 1);
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      // Raster readback crosses an engine task runner. Await it in the real
      // async zone; waiting directly in testWidgets stalls the fake clock.
      final sample = await tester.runAsync(() async {
        final image = await render.toImage();
        try {
          final rgba = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          List<int> pixel(int x, int y) => List<int>.generate(
            4,
            (i) => rgba.getUint8((y * image.width + x) * 4 + i),
          );
          return (pixel(80, 20), pixel(80, 50), pixel(20, 20));
        } finally {
          image.dispose();
        }
      });
      expect(sample, isNotNull);
      final (line, box, underlay) = sample!;
      expect(line, [255, 0, 0, 255], reason: 'projected line center');
      expect(box[0], closeTo(127, 1), reason: 'half-alpha box');
      expect(box[2], 255);
      expect(underlay, [255, 255, 255, 255], reason: 'underlay unchanged');
    },
  );
}
