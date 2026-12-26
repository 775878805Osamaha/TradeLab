import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

void main() {
  final config = Platform.environment['S26_CANDLE_CONFIG'];
  final out = Platform.environment['GESTURE_OUT'];
  testWidgets('actual OHLC raster survives display density and zoom', (
    tester,
  ) async {
    if (config == null) return;
    await tester.runAsync(() async {
      final f = File(config);
      final spec = jsonDecode(f.readAsStringSync()) as Map;
      final bytes = File('${f.parent.path}/binance-spot.json')
          .readAsBytesSync();
      expect(sha256.convert(bytes).toString(), spec['binance_sha256']);
      final rows = (jsonDecode(utf8.decode(bytes)) as List).cast<List>();
      expect(rows.length, 24);
      final candles = <TradeCandle>[];
      for (final r in rows) {
        expect(r[0], (spec['first_open_ms'] as int) + candles.length * 300000);
        expect(r[6], (r[0] as int) + 299999);
        final p = List.generate(4, (j) => double.parse(r[j + 1] as String));
        candles.add(TradeCandle(p[0], p[1], p[2], p[3]));
      }
      const height = 200.0;
      const up = ui.Color(0xff089981), down = ui.Color(0xfff23645);
      final scale = ChartPriceScale(
        (spec['bottom_price'] as num).toDouble(),
        (spec['top_price'] as num).toDouble(),
        height,
      );
      final report = <Map<String, Object>>[];
      for (final dpr in [1.0, 1.5, 2.0, 3.0]) {
        for (final spacing in [6.0, 9.5, 14.0]) {
          for (final dark in [true, false]) {
            final width = spacing * candles.length;
            final viewport = ChartViewport(barWidth: spacing);
            final picture = ui.PictureRecorder();
            final canvas = ui.Canvas(picture)..scale(dpr);
            canvas.drawColor(
              dark ? const ui.Color(0xff000000) : const ui.Color(0xffffffff),
              ui.BlendMode.src,
            );
            PineWorkspaceCandlePainter(
              candles,
              viewport,
              scale,
              up,
              down,
              nativeRaster: true,
              devicePixelRatio: dpr,
            ).paint(canvas, ui.Size(width, height));
            final drawing = picture.endRecording();
            final image = await drawing.toImage(
              (width * dpr).round(),
              (height * dpr).round(),
            );
            try {
              final bgra = (await image.toByteData())!;
              int rgba(int x, int y) =>
                  bgra.getUint32((image.width * y + x) * 4);
              var worstWickEdge = 0.0;
              for (var i = 0; i < candles.length; i++) {
                final c = candles[i];
                final x = viewport.chartX(
                  index: i,
                  plotWidth: width,
                  candleCount: candles.length,
                );
                final px = (x * dpr).floor();
                final argb = (c.close >= c.open ? up : down).toARGB32();
                final expected = ((argb & 0xffffff) << 8) | 255;
                final ys = [
                  for (var y = 0; y < image.height; y++)
                    if (rgba(px, y) == expected) y,
                ];
                expect(ys, isNotEmpty, reason: 'candle $i at $dpr×/$spacing');
                expect(ys.length, ys.last - ys.first + 1);
                for (final e in [
                  (ys.first - scale.y(c.high) * dpr).abs(),
                  (ys.last - scale.y(c.low) * dpr).abs(),
                ]) {
                  expect(e, lessThanOrEqualTo(0.501));
                  if (e > worstWickEdge) worstWickEdge = e;
                }
              }
              report.add({
                'dpr': dpr,
                'spacing': spacing,
                'dark': dark,
                'candles': candles.length,
                'max_wick_edge_px': worstWickEdge,
              });
              if (out != null && dpr == 2 && spacing == 9.5) {
                final png = (await image.toByteData(
                  format: ui.ImageByteFormat.png,
                ))!;
                File('$out/raster-2x-zoom-${dark ? 'dark' : 'light'}.png')
                    .writeAsBytesSync(png.buffer.asUint8List());
              }
            } finally {
              image.dispose();
              drawing.dispose();
            }
          }
        }
      }
      if (out != null) {
        File('$out/raster-matrix.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'scope':
                'TradeLab rendered-pixel invariants, not TradingView parity',
            'binance_sha256': spec['binance_sha256'],
            'frames': report,
          }),
        );
      }
    });
  }, skip: config == null);
}
