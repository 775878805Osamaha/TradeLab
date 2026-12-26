import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

// Independent continuous bar number for zero horizontal padding. The
// source UTC changes by 180000 ms for one unit of this coordinate.
double _bar(ChartViewport view, double x, double width, int n) =>
    (n - .5) - view.scrollBars - (width - x) / view.barWidth;

void main() {
  test('affine chart motion, independent price projection and host timing', () {
    const n = 2048;
    var maxPixelError = 0.0, maxUtcError = 0.0, maxRelativePriceError = 0.0;
    var cases = 0, prices = 0;
    for (final width in [240.0, 328.0, 390.0, 732.0]) {
      for (final spacing in [5.0, 9.75, 18.5, 30.0]) {
        final original = ChartViewport(barWidth: spacing, scrollBars: 768.25);
        for (final fraction in [.05, .25, .5, .75, .95]) {
          final x = width * fraction;
          for (final delta in [-7.5, 0.0, 8.0]) {
            final panned = original.pan(deltaX: delta, plotWidth: width, candleCount: n);
            final at = _bar(original, x, width, n);
            expect(_bar(panned, x + delta, width, n), closeTo(at, 1e-9));
            for (final factor in [.4, .85, 1.0, 1.25, 3.0]) {
              final changed = original.pinch(scale: factor, initialFocalX: x,
                  currentFocalX: x + delta, plotWidth: width, candleCount: n);
              final expectedSpacing = (spacing * factor).clamp(5.0, 30.0);
              final nearest = at.round();
              final expectedX = x + delta + (nearest - at) * expectedSpacing;
              final actualX = changed.chartX(index: nearest,
                  plotWidth: width, candleCount: n);
              maxPixelError = math.max(maxPixelError, (expectedX - actualX).abs());
              maxUtcError = math.max(maxUtcError,
                  (_bar(changed, x + delta, width, n) - at).abs() * 180000);
              expect(changed.barWidth, closeTo(expectedSpacing, 1e-12));
              cases++;
            }
          }
        }
      }
    }
    for (final log in [false, true]) {
      for (final invert in [false, true]) {
        for (final h in [180.0, 360.0, 640.0]) {
          final original = ChartPriceScale(25, 400, h,
              logarithmic: log, inverted: invert);
          for (final f in [0.0, .1, .25, .5, .75, .9, 1.0]) {
            final q = invert ? f : 1 - f;
            final expected = log ? 25 * math.pow(16, q).toDouble() : 25 + 375 * q;
            for (final drag in [-150.0, -42.0, 0.0, 30.0, 150.0]) {
              final changed = original.dragPriceAxis(deltaY: drag, focalY: h * f);
              final fraction = (changed.price(h * f) - expected).abs() / expected;
              maxRelativePriceError = math.max(maxRelativePriceError, fraction);
              final span = log ? math.log(changed.maximum / changed.minimum) :
                  changed.maximum - changed.minimum;
              final expectedSpan = (log ? math.log(16) : 375.0) *
                  math.exp(drag.clamp(-120.0, 120.0) / 240);
              expect(span, closeTo(expectedSpan, expectedSpan * 1e-10));
              prices++;
            }
          }
        }
      }
    }
    expect(maxPixelError, lessThan(1e-7));
    expect(maxUtcError, lessThan(.001));
    expect(maxRelativePriceError, lessThan(1e-10));

    // Host elapsed time for batches of transform math only. This is not
    // a frame-duration measurement, a phone result or a performance gate.
    final durations = <int>[];
    var checksum = 0.0;
    const batchSize = 512;
    for (var batch = -16; batch < 128; batch++) {
      final timer = Stopwatch()..start();
      for (var i = 0; i < batchSize; i++) {
        final origin = ChartViewport(scrollBars: 700 + (i % 21) / 8);
        final changed = origin.pan(deltaX: i % 13 - 6.0, plotWidth: 360, candleCount: n)
            .pinch(scale: .8 + (i % 53) / 100, initialFocalX: 180,
                currentFocalX: 182, plotWidth: 360, candleCount: n);
        final index = changed.indexAt(x: 182, plotWidth: 360, candleCount: n)!;
        checksum += changed.chartX(index: index, plotWidth: 360, candleCount: n);
      }
      timer.stop();
      if (batch >= 0) durations.add(timer.elapsedMicroseconds);
    }
    expect(checksum, greaterThan(0));
    durations.sort();
    int percentile(double p) => durations[(durations.length * p).ceil() - 1];
    debugPrintSynchronously(jsonEncode({
      'trace': 'ep40.chart.transform.v1',
      'scope': 'flutter_host_transform_math_only',
      'motion_cases': cases, 'price_cases': prices,
      'max_logical_px_error': maxPixelError, 'max_3m_utc_ms_error': maxUtcError,
      'max_relative_price_error': maxRelativePriceError,
      'batch_size': batchSize, 'batches': durations.length,
      'p50_batch_us': percentile(.5), 'p95_batch_us': percentile(.95),
      'p99_batch_us': percentile(.99),
    }));
  });

  for (final ar in [false, true]) {
    testWidgets('pointer sequence preserves the same candle coordinate ar=$ar', (t) async {
      final candles = List.generate(256, (i) => TradeCandle(
          90 + i / 10, 94 + i / 10, 89 + i / 10, 92 + i / 10));
      const key = Key('ep40-traced-candles');
      await t.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Center(child: SizedBox(width: 390, height: 570,
          child: Material(child: PineViewportGesturePane(
            candles: candles,
            initialViewport: const ChartViewport(scrollBars: 42),
            revealedOpenUtcMs: List.generate(candles.length, (i) => 1735689600000 + 180000 * i),
            witnessStyle: const PineViewportWitnessStyle(reserveCompactLegend: true),
            plot: (view, scale, size) => CustomPaint(key: key, size: size,
                painter: PineWorkspaceCandlePainter(candles, view, scale,
                    const Color(0xff089981), const Color(0xfff23645))),
          )),
        )),
      ));
      await t.pumpAndSettle();
      final plot = find.byKey(key);
      final box = t.getRect(plot);
      final center = box.center;
      ChartViewport read() =>
          (t.widget<CustomPaint>(plot).painter! as PineWorkspaceCandlePainter).viewport;
      final pan = await t.startGesture(center);
      await pan.moveBy(const Offset(30, 0));
      await t.pump();
      final touchStart = read();
      await pan.moveBy(const Offset(24, 0));
      await t.pump();
      final moved = (read().scrollBars - touchStart.scrollBars) * read().barWidth;
      expect(moved, closeTo(24, 1e-7));
      await pan.up();
      await t.pumpAndSettle();
      final a = await t.startGesture(center - const Offset(36, 0), pointer: 11);
      final b = await t.startGesture(center + const Offset(36, 0), pointer: 12);
      for (final offset in [12.0, 16.0, 8.0]) {
        await a.moveBy(Offset(-offset, 0));
        await b.moveBy(Offset(offset, 0));
        await t.pump();
      }
      final before = read();
      final anchor = _bar(before, box.width / 2, box.width, candles.length);
      await a.moveBy(const Offset(-12, 0));
      await b.moveBy(const Offset(12, 0));
      await t.pump();
      final after = read();
      final drift = (_bar(after, box.width / 2, box.width, candles.length) - anchor).abs();
      expect(after.barWidth / before.barWidth, closeTo(168 / 144, 1e-7));
      expect(drift * after.barWidth, lessThan(1e-6));
      await b.up();
      await a.up();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      debugPrintSynchronously(jsonEncode({
        'trace': 'ep40.chart.pointer.v1', 'locale': ar ? 'ar' : 'en',
        'scope': 'flutter_widget_synthetic_3m', 'plot_width': box.width,
        'pan_logical_px': moved, 'pinch_ratio': after.barWidth / before.barWidth,
        'focus_drift_logical_px': drift * after.barWidth,
      }));
    });
  }
}
