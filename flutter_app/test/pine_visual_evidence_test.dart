import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

PineChartFrame _witness() {
  final result = PineResult.fromWire(<String, Object?>{
    'version': 1,
    'ok': true,
    // Synthetic diagnostic fixture, not a signed TradingView response.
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
    'events': [
      for (var i = 0; i < 2; i++)
        <String, Object?>{
          'time': 60000 * i,
          'time_close': 60000 * (i + 1),
          'tick': <String, Object?>{
            'bar_index': i,
            'confirmed': true,
            'plots': <Object?>[],
          },
        },
    ],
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
        <String, Object?>{
          'kind': 'line',
          'id': 3,
          'xloc': 'xloc.bar_index',
          'x1': 0,
          'x2': 1,
          'y1': 117,
          'y2': 117,
          'width': 2,
          'style': 'line.style_dashed',
          'color': '#00FF00',
        },
      ],
      'retained_trace': <Object?>[],
    },
  }, expectedMode: PineMode.historical);
  const bar = TradeCandle(105, 120, 100, 115, sourceVolume: 1);
  return PineChartFrame.project(
    result: result,
    revealed: const [
      PineChartCandle(bar, 0, 60000),
      PineChartCandle(bar, 60000, 120000),
    ],
    viewport: const ChartViewport(barWidth: 20),
    priceScale: const ChartPriceScale(100, 120, 80),
    plotWidth: 100,
  );
}

void main() {
  for (final (theme, channel) in [('light', 255), ('dark', 20)]) {
    testWidgets('Pine isolated calibrated overlay: $theme', (tester) async {
      final frame = _witness();
      final boundary = GlobalKey();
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
                    ColoredBox(
                      color: Color.fromARGB(255, channel, channel, channel),
                    ),
                    PineChartOverlay(frame: frame),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final measured = await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: 1);
        try {
          final raw = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int rgba(int x, int y) => raw.getUint32((y * image.width + x) * 4);
          final out = Platform.environment['TRADELAB_VISUAL_OUTPUT_DIR'];
          if (out != null) {
            final dir = await Directory(out).create(recursive: true);
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File('${dir.path}/pine-isolated-$theme.png').writeAsBytes(
              png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            );
          }
          const red = 0xff0000ff;
          const green = 0x00ff00ff;
          final bg = channel << 24 | channel << 16 | channel << 8 | 255;
          return (
            image.width,
            image.height,
            List.generate(
              80,
              (i) => i,
            ).where((y) => rgba(80, y) == red).toList(),
            rgba(80, 50),
            rgba(20, 20) == bg,
            rgba(72, 12) == green,
            rgba(78, 12) == bg,
            rgba(82, 12) == green,
          );
        } finally {
          image.dispose();
        }
      });
      expect(measured, isNotNull);
      final (width, height, redStroke, box, untouched, dashA, gap, dashB) =
          measured!;
      expect((width, height), (100, 80));
      expect(redStroke, [18, 19, 20, 21], reason: '4-pixel line width');
      expect((box >> 24) & 255, closeTo(channel * 127 / 255, 1));
      expect((box >> 16) & 255, closeTo(channel * 127 / 255, 1));
      expect((box >> 8) & 255, closeTo(128 + channel * 127 / 255, 1));
      expect(box & 255, 255);
      expect(untouched, isTrue);
      expect((dashA, gap, dashB), (true, true, true));
    });
  }
}
