import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

import 'isolated_filled_candle_witness.dart';

class _CandleFrame extends CustomPainter {
  const _CandleFrame(this.rows, this.viewport, this.scale);
  final List<TradeCandle> rows;
  final ChartViewport viewport;
  final ChartPriceScale scale;
  @override
  void paint(Canvas canvas, Size size) {
    final (first, end) = viewport.visibleIndices(
      plotWidth: size.width,
      candleCount: rows.length,
    );
    paintIsolatedFilledCandles(
      canvas: canvas,
      candles: rows,
      viewport: viewport,
      scale: scale,
      symbols: const ChartSymbolSettings(),
      plotWidth: size.width,
      first: first,
      end: end,
    );
  }

  @override
  bool shouldRepaint(covariant _CandleFrame old) => true;
}

void main() {
  final source = Platform.environment['GESTURE_BARS'];
  final geometry = Platform.environment['GESTURE_GEOMETRY'];
  final output = Platform.environment['GESTURE_OUT'];
  if ([source, geometry, output].whereType<String>().isNotEmpty &&
      [source, geometry, output].whereType<String>().length != 3) {
    throw const FormatException('Provide the complete private gesture fixture');
  }
  final rows = <TradeCandle>[];
  final opens = <int>[];
  if (source != null) {
    final bytes = File(source).readAsBytesSync();
    final provenance = jsonDecode(File(geometry!).readAsStringSync()) as Map;
    if (sha256.convert(bytes).toString() != provenance['kline_sha256']) {
      throw const FormatException('Unexpected Binance fixture digest');
    }
    for (final r in (jsonDecode(utf8.decode(bytes)) as List).cast<List>()) {
      final start = r[0] as int;
      if (start < 1796901300000 || start >= 1796929800000) continue;
      if (start != 1796901300000 + rows.length * 300000 ||
          r[6] != start + 299999) {
        throw const FormatException(
          'Expected contiguous confirmed 5-minute bars',
        );
      }
      final p = List.generate(4, (i) => double.parse(r[i + 1] as String));
      rows.add(TradeCandle(p[0], p[1], p[2], p[3]));
      opens.add(start);
    }
    if (rows.length != 95)
      throw const FormatException('Expected 95 confirmed bars');
  } else {
    for (var i = 0; i < 95; i++) {
      final p = 100 + i / 4;
      rows.add(TradeCandle(p, p + 2, p - 2, p + 1));
      opens.add(1796901300000 + i * 300000);
    }
  }

  test('UTC ruler labels only the exact revealed prefix', () {
    final midnight = DateTime.utc(2026, 12, 10).millisecondsSinceEpoch;
    final raw = [midnight, midnight + 300000];
    expect(PineWitnessTimeAxis.validated(raw, 1), isEmpty);
    expect(PineWitnessTimeAxis.validated(raw.reversed.toList(), 2), isEmpty);
    final times = PineWitnessTimeAxis.validated(raw, 2);
    raw[1] = 0;
    expect(PineWitnessTimeAxis.label(times, 0), '12/10');
    expect(PineWitnessTimeAxis.label(times, 1), '00:05');
    expect(PineWitnessTimeAxis.label(times, 2), '#2');
  });

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets(
      'workspace gestures share unchanged OHLC and transforms ($theme)',
      (tester) async {
        late ChartViewport viewport;
        late ChartPriceScale scale;
        late Size plotSize;
        const key = ValueKey('gesture-repaint');
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            home: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 480,
                  height: 300,
                  child: Material(
                    child: PineViewportGesturePane(
                      candles: rows,
                      revealedOpenUtcMs: opens,
                      plot: (v, p, s) {
                        viewport = v;
                        scale = p;
                        plotSize = s;
                        return CustomPaint(painter: _CandleFrame(rows, v, p));
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final surface = find.byKey(key);
        double x(int index) => viewport.chartX(
          index: index,
          candleCount: rows.length,
          plotWidth: plotSize.width,
        );
        final digests = <String, String>{};
        final geometry = <String, double>{};
        Future<void> capture(String name) async {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              surface,
            );
            final image = await boundary.toImage(pixelRatio: 2);
            try {
              final packed = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final bytes = Uint8List.sublistView(packed!);
              digests[name] = sha256.convert(bytes).toString();
              if (output != null)
                File('$output/$theme-$name.png').writeAsBytesSync(bytes);
            } finally {
              image.dispose();
            }
          });
        }

        await capture('initial');

        const inspected = 70;
        final oldX = x(inspected);
        final pan = await tester.startGesture(const Offset(160, 94));
        await pan.moveBy(const Offset(28, 0));
        await pan.moveBy(const Offset(36, 0));
        await pan.up();
        await tester.pump();
        expect(x(inspected), greaterThan(oldX + 20));
        final afterPan = x(inspected);
        geometry['panLogicalPixels'] = afterPan - oldX;
        await capture('pan');

        final a = await tester.startGesture(
          Offset(afterPan - 36, 140),
          pointer: 1,
        );
        final b = await tester.startGesture(
          Offset(afterPan + 36, 140),
          pointer: 2,
        );
        await a.moveBy(const Offset(-10, 0));
        await b.moveBy(const Offset(10, 0));
        await a.moveBy(const Offset(-14, 0));
        await b.moveBy(const Offset(14, 0));
        await tester.pump();
        final pinchAnchor = x(inspected);
        final initialWidth = viewport.barWidth;
        await a.moveBy(const Offset(-14, 0));
        await b.moveBy(const Offset(14, 0));
        await tester.pump();
        expect(viewport.barWidth, greaterThan(initialWidth));
        expect(x(inspected), closeTo(pinchAnchor, 3));
        geometry['pinchAnchorDriftLogicalPixels'] = (x(inspected) - pinchAnchor)
            .abs();
        geometry['pinchSpacingBefore'] = initialWidth;
        geometry['pinchSpacingAfter'] = viewport.barWidth;
        await b.up();
        await a.up();
        await tester.pump();
        await capture('pinch');

        final beforeAxis = viewport;
        final oldSpan = scale.maximum - scale.minimum;
        final anchorPrice = scale.price(105);
        geometry['priceSpanBefore'] = oldSpan;
        final price = await tester.startGesture(const Offset(450, 80));
        await price.moveBy(const Offset(0, 25));
        await price.moveBy(const Offset(0, 28));
        await price.up();
        await tester.pump();
        expect(viewport, beforeAxis);
        expect(scale.maximum - scale.minimum, greaterThan(oldSpan));
        expect(scale.price(105), closeTo(anchorPrice, 1e-7));
        geometry['priceAnchorDrift'] = (scale.price(105) - anchorPrice).abs();
        geometry['priceSpanAfter'] = scale.maximum - scale.minimum;
        await capture('price');

        final beforeTimeWidth = viewport.barWidth;
        final beforeTimeMinimum = scale.minimum;
        final timeAnchor = viewport.indexAt(
          x: 190,
          plotWidth: plotSize.width,
          candleCount: rows.length,
        )!;
        final startAx = x(timeAnchor);
        final time = await tester.startGesture(Offset(startAx + 30, 289));
        await time.moveBy(const Offset(-30, 0));
        await time.moveBy(const Offset(-32, 0));
        await time.up();
        await tester.pump();
        expect(viewport.barWidth, lessThan(beforeTimeWidth));
        expect(scale.minimum, beforeTimeMinimum);
        expect(x(timeAnchor), closeTo(startAx, 1e-7));
        geometry['timeRulerAnchorDriftLogicalPixels'] =
            (x(timeAnchor) - startAx).abs();
        geometry['timeRulerSpacingBefore'] = beforeTimeWidth;
        geometry['timeRulerSpacingAfter'] = viewport.barWidth;
        await capture('time');

        final point = Offset(plotSize.width / 2, 110);
        expect(
          viewport.indexAt(
            x: point.dx,
            plotWidth: plotSize.width,
            candleCount: rows.length,
          ),
          isNotNull,
        );
        await tester.tapAt(point);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await capture('crosshair');
        expect(digests.values.toSet(), hasLength(6));
        await tester.tapAt(point);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(point);
        await tester.pumpAndSettle();
        await capture('reset');
        expect(digests['reset'], digests['initial']);
        expect(rows, hasLength(95));
        if (output != null)
          File('$output/$theme-receipt.json').writeAsStringSync(
            jsonEncode({
              'source': 'official Binance 95 confirmed bars, not native TradingView OHLC',
              'scope': 'Flutter test gesture events + PNG snapshots, not device timing/motion',
              'digests': digests,
              'measured': geometry,
            }),
          );
      },
    );
  }
}
