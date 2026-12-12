import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';

import 'isolated_filled_candle_witness.dart';

void main() {
  const required = ['MOBILE_BARS', 'MOBILE_GEOMETRY', 'MOBILE_OUT'];
  final provided = required.where(Platform.environment.containsKey).length;
  if (provided != 0 && provided != required.length) {
    throw const FormatException('Provide all 3 owner-local input/output paths');
  }
  testWidgets(
    'calibrated Binance closed crop in isolated TradeLab candle painter',
    (tester) async {
      await tester.runAsync(() async {
        final input = File(Platform.environment['MOBILE_BARS']!)
            .readAsBytesSync();
        final geometry = jsonDecode(
          File(Platform.environment['MOBILE_GEOMETRY']!).readAsStringSync(),
        ) as Map;
        expect(sha256.convert(input).toString(), geometry['kline_sha256']);
        final bars = jsonDecode(utf8.decode(input)) as List;
        expect(bars.length, 98);
        const start = 1796901300000; // Dec 10 11:15 UTC
        const lastClose =
            1796929800000; // Dec 10 19:10 UTC, first live bar omitted
        final candles = <TradeCandle>[];
        for (final item in bars.cast<List>()) {
          final open = item[0] as int;
          if (open < start || open >= lastClose) continue;
          expect(open, start + candles.length * 300000);
          expect(item[6], open + 299999);
          final o = double.parse(item[1] as String);
          final h = double.parse(item[2] as String);
          final l = double.parse(item[3] as String);
          final c = double.parse(item[4] as String);
          final volume = double.parse(item[5] as String);
          expect([o, h, l, c, volume].every((v) => v.isFinite), isTrue);
          expect(
            l > 0 && l <= o && l <= c && h >= o && h >= c && volume >= 0,
            isTrue,
          );
          candles.add(TradeCandle(o, h, l, c, sourceVolume: volume));
        }
        expect(candles.length, 95);
        const plotRight = 838.0;
        const nativeTop = 124.0;
        const nativePriceHeight = 1676.0;
        final resultDir = Directory(Platform.environment['MOBILE_OUT']!)
          ..createSync();
        for (final dark in [false, true]) {
          final theme = dark ? 'dark' : 'light';
          final data = geometry[theme] as Map;
          final step = (data['x_spacing_px'] as num).toDouble();
          final originX = (data['x_zero_12utc'] as num).toDouble();
          final ySlope = (data['y_per_usdt_px'] as num).toDouble();
          final yIntercept = (data['y_at_zero'] as num).toDouble();
          final firstX = originX - 9 * step;
          final scroll = candles.length - .5 + (firstX - plotRight) / step;
          final viewport = ChartViewport(
            barWidth: step,
            scrollBars: scroll,
            rightMarginBars: 0,
          );
          expect(
            viewport.chartX(
              index: 0,
              candleCount: candles.length,
              plotWidth: plotRight,
            ),
            closeTo(firstX, 1e-9),
          );
          final scale = ChartPriceScale(
            (nativeTop + nativePriceHeight - yIntercept) / ySlope,
            (nativeTop - yIntercept) / ySlope,
            nativePriceHeight,
          );
          for (final snapped in [false, true]) {
            final rec = ui.PictureRecorder();
            final canvas = Canvas(rec);
            final bg = dark ? Colors.black : Colors.white;
            canvas.drawColor(bg, BlendMode.src);
            canvas.clipRect(
              const Rect.fromLTRB(28, nativeTop, plotRight, 1800),
            );
            canvas.translate(0, nativeTop);
            final grid = Paint()
              ..color = (dark
                  ? const Color(0xff303030)
                  : const Color(0xffdddddd));
            // Use the chart's common transforms; fitted grid positions are
            // calibration only and excluded from the comparability claim.
            for (final price
                in (data['absolute_price_ticks'] as List).cast<int>()) {
              final y = scale.y(price.toDouble());
              for (int x = 28; x < plotRight; x += 10) {
                canvas.drawRect(Rect.fromLTWH(x.toDouble(), y, 2, 2), grid);
              }
            }
            paintIsolatedFilledCandles(
              canvas: canvas,
              candles: candles,
              viewport: viewport,
              scale: scale,
              symbols: const ChartSymbolSettings(),
              plotWidth: plotRight,
              first: 0,
              end: candles.length,
              snapThinWicks: snapped,
            );
            final picture = rec.endRecording();
            try {
              final image = await picture.toImage(1073, 2048);
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                File(
                  '${resultDir.path}/${theme}-${snapped ? 'snap' : 'base'}.png',
                ).writeAsBytesSync(
                  bytes!.buffer.asUint8List(
                    bytes.offsetInBytes,
                    bytes.lengthInBytes,
                  ),
                );
              } finally {
                image.dispose();
              }
            } finally {
              picture.dispose();
            }
          }
        }
      });
    },
    skip: provided == 0,
  );
}
