import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, LogicalKeyboardKey;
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
  testWidgets('crosshair keyboard traverses only revealed and visible candles',
      (tester) async {
    final rows = List.generate(80,
        (i) => TradeCandle(100 + i / 10, 102 + i / 10, 99 + i / 10, 101 + i / 10));
    final times = List.generate(rows.length, (i) => 1710000000000 + 60000 * i);
    const cursor = ValueKey('chart-crosshair-keyboard');
    const crosshair = ValueKey('pine-witness-crosshair');
    await tester.pumpWidget(MaterialApp(
      home: Center(child: SizedBox(width: 350, height: 410,
        child: PineViewportGesturePane(
          candles: rows, revealedOpenUtcMs: times,
          initialViewport: const ChartViewport(barWidth: 10, scrollBars: 15),
          witnessStyle: const PineViewportWitnessStyle(
            calendarGrid: true, reserveCompactLegend: true),
          plot: (_, __, ___) => const SizedBox.expand(),
        ),
      )),
    ));
    final cursorTarget = find.descendant(
        of: find.byKey(cursor), matching: find.byType(SizedBox));
    final cursorFocus = Focus.of(tester.element(cursorTarget));
    for (var tab = 1; tab <= 3; tab++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(cursorFocus.hasPrimaryFocus, tab == 3,
          reason: 'Price and Time keep their places before the new crosshair.');
    }
    int? inspected() {
      final dynamic painter =
          tester.widget<CustomPaint>(find.byKey(crosshair)).painter;
      final point =
          painter.inspection.value as ({int index, double price})?;
      return point?.index;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final start = inspected();
    expect(start, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(inspected(), start! + 1);
    for (var i = 0; i < 82; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.pump();
    final right = inspected();
    expect(right, lessThan(rows.length - 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(inspected(), right);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(inspected(), isNull);
  });

  final source = Platform.environment['GESTURE_BARS'];
  final geometry = Platform.environment['GESTURE_GEOMETRY'];
  final output = Platform.environment['GESTURE_OUT'];
  final fontPath = Platform.environment['GESTURE_FONT'];
  if (output != null && (fontPath == null || !File(fontPath).existsSync())) {
    throw StateError('A real GESTURE_FONT is required for visual evidence');
  }
  ThemeData sceneTheme(bool dark) {
    final base = ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
    );
    return fontPath == null
        ? base
        : base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'TradeLabEvidenceSans'),
          );
  }

  if (fontPath != null) {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUpAll(() async {
      final bytes = File(fontPath).readAsBytesSync();
      await (FontLoader(
        'TradeLabEvidenceSans',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    });
  }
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

  test('trend uses the same source transforms and hides unrevealed ends', () {
    const viewport = ChartViewport(barWidth: 12);
    const scale = ChartPriceScale(80, 120, 100);
    const plot = Size(50, 100);
    const times = [10, 20, 30];
    final a = PineWitnessTrend.pick(
      const Offset(20, 25),
      times,
      viewport,
      scale,
      plot,
    );
    final b = PineWitnessTrend.pick(
      const Offset(44, 75),
      times,
      viewport,
      scale,
      plot,
    );
    final trend = PineWitnessTrend(a!, b!);
    expect(a, (openUtcMs: 10, price: 110.0));
    expect(b, (openUtcMs: 30, price: 90.0));
    expect(trend.endpoints(times, viewport, scale, plot), (
      const Offset(20, 25),
      const Offset(44, 75),
    ));
    expect(trend.endpoints(const [10, 20], viewport, scale, plot), isNull);
    expect(
      trend.endpoints(const [100, 200, 300], viewport, scale, plot),
      isNull,
    );
    expect(
      PineWitnessTrend.pick(const Offset(2, 40), times, viewport, scale, plot),
      isNull,
    );
  });

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('opt-in trend line paints, undoes and fences Replay ($theme)', (
      tester,
    ) async {
      const surface = ValueKey('draw-repaint');
      var count = rows.length;
      var contextId = 'BINANCE:BTCUSDT/5';
      var tools = true;
      var plotBuilds = 0;
      Future<void> scene() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: sceneTheme(dark),
            home: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: surface,
                child: SizedBox(
                  width: 480,
                  height: 300,
                  child: Scaffold(
                    body: PineViewportGesturePane(
                      key: ValueKey(contextId),
                      candles: rows.take(count).toList(growable: false),
                      revealedOpenUtcMs: opens
                          .take(count)
                          .toList(growable: false),
                      drawingWitness: tools,
                      plot: (v, p, s) {
                        plotBuilds++;
                        return CustomPaint(
                          painter: _CandleFrame(
                            rows.take(count).toList(),
                            v,
                            p,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<String> pixels([String? capture]) async {
        String? digest;
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(surface),
          );
          final image = await boundary.toImage();
          try {
            if (capture != null && output != null) {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File('$output/$theme-trend-$capture.png')
                  .writeAsBytesSync(Uint8List.sublistView(png!));
            }
            final data = await image.toByteData();
            final bytes = Uint8List.sublistView(data!);
            // Ignore the toolbar where the button's enabled state also changes.
            digest = sha256
                .convert(bytes.sublist(image.width * 44 * 4))
                .toString();
          } finally {
            image.dispose();
          }
        });
        return digest!;
      }

      Future<void> tool(String label) async {
        await tester.tap(find.byTooltip(label));
        await tester.pumpAndSettle();
      }

      Future<void> draw() async {
        await tool('Trend line');
        await tester.tapAt(const Offset(170, 135));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(300, 180));
        await tester.pumpAndSettle();
      }

      await scene();
      final base = await pixels('base');
      final buildsBefore = plotBuilds;
      await draw();
      expect(
        plotBuilds,
        buildsBefore,
        reason: 'annotations do not rebuild Pine/candle projections',
      );
      final drawn = await pixels('line');
      expect(drawn, isNot(base));
      // Compare with a clean pane on the exact short prefix.
      count = rows.length - 30;
      await scene();
      final rewind = await pixels('rewind');
      count = rows.length;
      await scene();
      expect(await pixels(), drawn);
      await tool('Undo last drawing');
      expect(await pixels(), base);
      count = rows.length - 30;
      await scene();
      expect(await pixels(), rewind);

      count = rows.length;
      await scene();
      await draw();
      contextId = 'BINANCE:BTCUSDT/15';
      await scene();
      expect(await pixels(), base);
      final buildsBeforeInspect = plotBuilds;
      final hold = await tester.startGesture(const Offset(180, 155));
      await tester.pump(const Duration(milliseconds: 550));
      final inspected = await pixels();
      expect(inspected, isNot(base));
      await hold.moveBy(const Offset(40, 28));
      await tester.pump();
      expect(await pixels('crosshair-drag'), isNot(inspected));
      expect(
        plotBuilds,
        buildsBeforeInspect,
        reason: 'crosshair motion must not rebuild Pine/candle projections',
      );
      await hold.up();
      tools = false;
      await scene();
      expect(find.byTooltip('Trend line'), findsNothing);
    });
  }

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
            theme: sceneTheme(dark),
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
        // Ruler ownership and zoom stay anchored to physical contact, not
        // the centroid after Flutter accepts the gesture past touch slop.
        const priceDownY = 80.0;
        final anchorPrice = scale.price(priceDownY);
        geometry['priceSpanBefore'] = oldSpan;
        final price = await tester.startGesture(const Offset(450, priceDownY));
        await price.moveBy(const Offset(0, 25));
        await price.moveBy(const Offset(0, 28));
        await price.up();
        await tester.pump();
        expect(viewport, beforeAxis);
        expect(scale.maximum - scale.minimum, greaterThan(oldSpan));
        expect(scale.price(priceDownY), closeTo(anchorPrice, 1e-7));
        geometry['priceAnchorDrift'] = (scale.price(priceDownY) - anchorPrice).abs();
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
        final time = await tester.startGesture(Offset(startAx, 289));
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
