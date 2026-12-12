import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  final path = Platform.environment['S25_RASTER_CONFIG'];
  testWidgets('measured native grid maps a closed candle slice', (
    tester,
  ) async {
    if (path == null) return;
    await tester.runAsync(() async {
      final manifest = File(path);
      final raw = jsonDecode(manifest.readAsStringSync()) as Map;
      final rawTheme = raw['theme'];
      if (rawTheme != null && rawTheme != 'light' && rawTheme != 'dark') {
        throw const FormatException('Unknown native raster theme');
      }
      final theme = rawTheme ?? 'dark';
      final root = manifest.parent;
      final bytes = File('${root.path}/binance-spot.json').readAsBytesSync();
      expect(sha256.convert(bytes).toString(), raw['binance_sha256']);
      final data = (jsonDecode(utf8.decode(bytes)) as List).cast<List>();
      final from = raw['first_open_ms'] as int;
      expect(data.length, 24);
      final candles = <TradeCandle>[];
      for (var i = 0; i < data.length; i++) {
        final r = data[i];
        expect(r[0], from + i * 300000);
        expect(r[6], (r[0] as int) + 299999);
        final p = List.generate(4, (j) => double.parse(r[j + 1] as String));
        candles.add(TradeCandle(p[0], p[1], p[2], p[3]));
      }
      const width = 144.0, height = 200.0;
      const viewport = ChartViewport(barWidth: 6);
      final scale = ChartPriceScale(
        (raw['bottom_price'] as num).toDouble(),
        (raw['top_price'] as num).toDouble(),
        height,
      );
      for (final snap in [false, true]) {
        final picture = ui.PictureRecorder();
        final canvas = ui.Canvas(picture);
        canvas.drawColor(
          theme == 'light'
              ? const ui.Color(0xffffffff)
              : const ui.Color(0xff000000),
          ui.BlendMode.src,
        );
        PineWorkspaceCandlePainter(
          candles,
          viewport,
          scale,
          const ui.Color(0xff00897b),
          const ui.Color(0xffe53935),
          nativeRaster: snap,
        ).paint(canvas, const ui.Size(width, height));
        final drawing = picture.endRecording();
        final image = await drawing.toImage(width.toInt(), height.toInt());
        try {
          final output = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '${root.path}/TradeLab-$theme-${snap ? 'snapped' : 'default'}.png',
          ).writeAsBytesSync(output!.buffer.asUint8List());
        } finally {
          image.dispose();
          drawing.dispose();
        }
      }
    });
  }, skip: path == null);
}
