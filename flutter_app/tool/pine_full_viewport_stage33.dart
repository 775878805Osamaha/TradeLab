import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';

final compact = Platform.environment['TL_VIEWPORT_SIZE'] == 'compact';
final screenshot = compact ? const Size(393, 760) : const Size(977, 942);
final rasterDpr = Platform.environment['TL_VIEWPORT_DPR'] == '2' ? 2.0 : 1.0;
const chartOffset = Offset(10, 28);
final paneSize = compact ? const Size(373, 690) : const Size(956, 855);
const rulerWidth = 69.0;
const timeHeight = 29.0;
final plotWidth = paneSize.width - rulerWidth;
final plotHeight = paneSize.height - timeHeight;

class _WitnessBinding extends WidgetsFlutterBinding {
  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) =>
      ViewConfiguration(
        logicalConstraints: BoxConstraints.tightFor(
          width: screenshot.width,
          height: screenshot.height,
        ),
        physicalConstraints: BoxConstraints.tightFor(
          width: screenshot.width * rasterDpr,
          height: screenshot.height * rasterDpr,
        ),
        devicePixelRatio: rasterDpr,
      );
}

void require(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}

Future<void> main() async {
  final binding = _WitnessBinding();
  final directory = Directory.current;
  final manifest = jsonDecode(
    File('${directory.path}/render-input.json').readAsStringSync(),
  ) as Map;
  final csv = File('${directory.path}/${manifest['source']}').readAsBytesSync();
  require(
    sha256.convert(csv).toString() == manifest['source_sha256'],
    'OHLC source changed',
  );
  final rows = LineSplitter.split(utf8.decode(csv))
      .skip(1)
      .map((s) => s.split(','))
      .toList();
  final start = DateTime.utc(2026, 12, 10, 17, 15);
  require(rows.length == 61, 'Wrong row count');
  for (var i = 0; i < rows.length; i++) {
    final time = start
        .add(Duration(minutes: 5 * i))
        .toIso8601String()
        .substring(11, 16);
    require(rows[i][0] == time, 'Wrong UTC open');
  }
  final root = GlobalKey();
  late ChartViewport viewport;
  late ChartPriceScale priceScale;
  Map<String, double> state() => {
    'spacing': viewport.barWidth,
    'scroll_bars': viewport.scrollBars,
    'price_minimum': priceScale.minimum,
    'price_maximum': priceScale.maximum,
  };
  Future<void> frame() async {
    await binding.endOfFrame.timeout(const Duration(seconds: 3));
  }

  Future<void> capture(String name) async {
    await frame();
    final target =
        root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await target.toImage(pixelRatio: rasterDpr);
    try {
      require(
        image.width == screenshot.width * rasterDpr &&
            image.height == screenshot.height * rasterDpr,
        'Unexpected image size',
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('${directory.path}/$name.png');
      require(!file.existsSync(), 'Refusing to replace witness PNG');
      file.writeAsBytesSync(bytes!.buffer.asUint8List(), flush: true);
    } finally {
      image.dispose();
    }
  }

  Future<void> pointer(PointerEvent event) async {
    binding.handlePointerEvent(event);
    await frame();
  }

  final result = <String, Object?>{};
  for (final captureCase in (manifest['captures'] as List).cast<Map>()) {
    final name = captureCase['name'] as String;
    require(RegExp(r'^[AB]-(light|dark)$').hasMatch(name), 'Bad witness name');
    final calibration =
        (jsonDecode(
              File('${directory.path}/${captureCase['calibration']}')
                  .readAsStringSync(),
            ) as Map)['viewport']
            as Map;
    final epoch = start.millisecondsSinceEpoch;
    final range = (calibration['open_utc_ms'] as List).cast<int>();
    final first = (range.first - epoch) ~/ 300000;
    final last = (range.last - epoch) ~/ 300000;
    final candles = List<TradeCandle>.unmodifiable(
      rows.sublist(first, last + 1).map((row) {
        final ohlc = row.sublist(1, 5).map(double.parse).toList();
        require(ohlc.every((n) => n.isFinite), 'Nonfinite OHLC');
        return TradeCandle(ohlc[0], ohlc[1], ohlc[2], ohlc[3]);
      }),
    );
    final times = List<int>.generate(
      candles.length,
      (i) => range.first + i * 300000,
    );
    // A smaller layout scales only the visible span, never the data. The
    // original reference was not recaptured at this size.
    final stretch = plotWidth / 887;
    final pitch = (calibration['bar_spacing_px'] as num).toDouble() * stretch;
    final x =
        ((calibration['last_center_x'] as num).toDouble() - chartOffset.dx) *
        stretch;
    final slope = (calibration['price_fit_px_per_unit'] as num).toDouble();
    final origin = (calibration['price_fit_origin_y'] as num).toDouble();
    final initial = ChartViewport(
      barWidth: pitch,
      scrollBars: (x - plotWidth) / pitch + .5,
    );
    final seed = ChartPriceScale(
      (chartOffset.dy + 826 - origin) / slope,
      (chartOffset.dy - origin) / slope,
      plotHeight,
    );
    final dark = calibration['theme'] == 'dark';
    final background = dark ? Colors.black : Colors.white;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          surface: background,
          surfaceContainer: background,
          onSurface: dark ? const Color(0xffb8b8b8) : Colors.black,
          outlineVariant: dark
              ? const Color(0xff303030)
              : const Color(0xffd3d3d3),
        );
    final volumes = rows
        .sublist(first, last + 1)
        .map((row) => double.parse(row[5]))
        .toList();
    require(
      volumes.every((v) => v.isFinite && v >= 0),
      'Invalid displayed volume',
    );
    final chartChrome = PineViewportWitnessChrome(
      title: 'Bitcoin / TetherUS · 5 · Binance',
      volumeUnit: 'BTC',
      revealedVolumes: volumes,
    );
    for (final chrome in [false, true]) {
      runApp(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(size: screenshot, devicePixelRatio: rasterDpr),
            child: child!,
          ),
          themeAnimationDuration: Duration.zero,
          theme: ThemeData(colorScheme: scheme, useMaterial3: true),
          home: RepaintBoundary(
            key: root,
            child: ColoredBox(
              color: chrome && dark ? const Color(0xff131313) : background,
              child: Stack(
                children: [
                  if (chrome)
                    Positioned(
                      left: 9,
                      top: 26,
                      width: paneSize.width + 3,
                      height: paneSize.height + 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: background,
                          border: Border.all(
                            color: dark
                                ? const Color(0xff242424)
                                : const Color(0xfff5f5f5),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: chartOffset.dx,
                    top: chartOffset.dy,
                    width: paneSize.width,
                    height: paneSize.height,
                    child: PineViewportGesturePane(
                      key: ValueKey('$name/$chrome'),
                      candles: candles,
                      initialViewport: initial,
                      revealedOpenUtcMs: times,
                      witnessStyle: PineViewportWitnessStyle(
                        initialPrice: seed,
                        priceWidth: rulerWidth,
                        timeHeight: timeHeight,
                        calendarGrid: true,
                        chrome: chrome ? chartChrome : null,
                      ),
                      plot: (v, p, s) {
                        viewport = v;
                        priceScale = p;
                        require(
                          s.width == plotWidth && s.height == plotHeight,
                          'Plot bounds changed',
                        );
                        return CustomPaint(
                          painter: PineWorkspaceCandlePainter(
                            candles,
                            v,
                            p,
                            const Color(0xff00897b),
                            const Color(0xffe53935),
                            nativeRaster: true,
                            devicePixelRatio: rasterDpr,
                            nativeLowerWickFloor: true,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await capture('TradeLab-$name-${chrome ? "chrome" : "calendar"}');
      if (name != 'B-light' || !chrome || rasterDpr != 1 || compact) continue;

      final initialState = state();
      // Real GestureDetector and Listener chain with controlled logical touches.
      // First movements traverse recognizer slop, not included in accepted drag.
      const anchor = Offset(390, 335);
      await pointer(const PointerDownEvent(pointer: 1, position: anchor));
      for (var i = 1; i <= 5; i++) {
        await pointer(
          PointerMoveEvent(
            pointer: 1,
            position: anchor.translate(18.0 * i, 0),
            delta: const Offset(18, 0),
          ),
        );
      }
      await pointer(
        PointerUpEvent(pointer: 1, position: anchor.translate(90, 0)),
      );
      final pan = state();
      require(
        pan['scroll_bars']! > initialState['scroll_bars']! &&
            pan['spacing'] == initialState['spacing'],
        'Horizontal pan did not isolate its axis',
      );
      require(
        pan['price_minimum'] == initialState['price_minimum'],
        'Pan changed calibrated price',
      );
      await capture('TradeLab-gesture-panned');

      const localFocus = 420.0;
      const globalFocus = Offset(localFocus + 10, 350);
      var a = globalFocus.translate(-60, 0), b = globalFocus.translate(60, 0);
      await pointer(PointerDownEvent(pointer: 2, position: a));
      await pointer(PointerDownEvent(pointer: 3, position: b));
      Future<void> expand(double by) async {
        a = a.translate(-by, 0);
        b = b.translate(by, 0);
        await pointer(
          PointerMoveEvent(pointer: 2, position: a, delta: Offset(-by, 0)),
        );
        await pointer(
          PointerMoveEvent(pointer: 3, position: b, delta: Offset(by, 0)),
        );
      }

      for (var i = 0; i < 4; i++) {
        await expand(6);
      }
      final anchorIndex = viewport.indexAt(
        x: localFocus,
        plotWidth: plotWidth,
        candleCount: candles.length,
      )!;
      double relative() =>
          (viewport.chartX(
                index: anchorIndex,
                plotWidth: plotWidth,
                candleCount: candles.length,
              ) -
              localFocus) /
          viewport.barWidth;
      final baseRatio = relative();
      final beforePinch = viewport.barWidth;
      await expand(20);
      final afterPinch = viewport.barWidth;
      final drift = (relative() - baseRatio).abs();
      require(afterPinch > beforePinch && drift < 1e-8, 'Anchored pinch drift');
      await pointer(PointerUpEvent(pointer: 3, position: b));
      await pointer(PointerUpEvent(pointer: 2, position: a));
      await capture('TradeLab-gesture-pinched');

      // Small near-vertical span, large vertical motion; the calibrated
      // candle spacing must not change.
      final verticalBase = viewport.barWidth;
      const c = Offset(400, 245), d = Offset(405, 405);
      await pointer(const PointerDownEvent(pointer: 4, position: c));
      await pointer(const PointerDownEvent(pointer: 5, position: d));
      final c2 = c.translate(-3, -40), d2 = d.translate(3, 40);
      await pointer(
        PointerMoveEvent(
          pointer: 4,
          position: c2,
          delta: const Offset(-3, -40),
        ),
      );
      await pointer(
        PointerMoveEvent(pointer: 5, position: d2, delta: const Offset(3, 40)),
      );
      await pointer(PointerUpEvent(pointer: 5, position: d2));
      await pointer(PointerUpEvent(pointer: 4, position: c2));
      require(
        viewport.barWidth == verticalBase,
        'Near-vertical pinch unexpectedly zoomed',
      );

      // Disambiguate single tap from double tap, then snapshot its crosshair
      // separately. The manifest carries coordinates, not Android rates.
      final beforeInspection = state();
      await capture('TradeLab-gesture-before-inspection');
      const inspection = Offset(455, 377);
      await pointer(const PointerDownEvent(pointer: 6, position: inspection));
      await pointer(const PointerUpEvent(pointer: 6, position: inspection));
      await Future<void>.delayed(const Duration(milliseconds: 360));
      await capture('TradeLab-gesture-inspected');
      require(
        jsonEncode(state()) == jsonEncode(beforeInspection),
        'Crosshair changed the viewport',
      );
      result.addAll({
        'initial': initialState,
        'pan': pan,
        'pinch_before_spacing': beforePinch,
        'pinch_after_spacing': afterPinch,
        'pinch_anchor_bar_units_drift': drift,
        'near_vertical_before_spacing': verticalBase,
        'near_vertical_after_spacing': viewport.barWidth,
        'crosshair_touch_point': [inspection.dx, inspection.dy],
      });

      // Use an independent mount with drawing toolbar and horizontal friction
      // enabled. Input is real host dispatch, not physical device sampling.
      final motionStyle = PineViewportWitnessStyle(
        initialPrice: seed,
        priceWidth: 69,
        timeHeight: 29,
        calendarGrid: true,
        chrome: chartChrome,
        editDrawings: true,
        fling: true,
      );
      runApp(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(colorScheme: scheme, useMaterial3: true),
          home: RepaintBoundary(
            key: root,
            child: ColoredBox(
              color: background,
              child: Stack(
                children: [
                  Positioned(
                    left: chartOffset.dx,
                    top: chartOffset.dy,
                    width: paneSize.width,
                    height: paneSize.height + 44,
                    child: PineViewportGesturePane(
                      key: const ValueKey('B-light/drawing-edit-fling'),
                      candles: candles,
                      revealedOpenUtcMs: times,
                      seriesIdentity: 'BINANCE:BTCUSDT/5',
                      initialViewport: initial,
                      drawingWitness: true,
                      witnessStyle: motionStyle,
                      plot: (v, p, s) {
                        viewport = v;
                        priceScale = p;
                        return CustomPaint(
                          painter: PineWorkspaceCandlePainter(
                            candles,
                            v,
                            p,
                            const Color(0xff00897b),
                            const Color(0xffe53935),
                            nativeRaster: true,
                            nativeLowerWickFloor: true,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await capture('TradeLab-drawing-empty');
      Future<void> tap(int id, Offset p) async {
        await pointer(PointerDownEvent(pointer: id, position: p));
        await pointer(PointerUpEvent(pointer: id, position: p));
        await Future<void>.delayed(const Duration(milliseconds: 370));
        await frame();
      }

      Offset tool(String tooltip) {
        final hits = <RenderBox>[];
        void scan(Element e) {
          if (e.widget case IconButton(tooltip: final name)
              when name == tooltip) {
            hits.add(e.findRenderObject()! as RenderBox);
          }
          e.visitChildElements(scan);
        }

        root.currentContext!.visitChildElements(scan);
        require(hits.length == 1, 'Expected one drawing tool');
        final box = hits.single;
        return box.localToGlobal(box.size.center(Offset.zero));
      }

      await tap(10, tool('Trend line'));
      await tap(11, const Offset(264, 330));
      await tap(12, const Offset(450, 470));
      await tap(13, tool('Trend line')); // exit adding mode
      await capture('TradeLab-drawing-created');
      await tap(14, const Offset(357, 400));
      await capture('TradeLab-drawing-selected');
      const editStart = Offset(264, 330);
      final editBefore = state();
      await pointer(PointerDownEvent(pointer: 15, position: editStart));
      for (var i = 1; i <= 5; i++) {
        await pointer(
          PointerMoveEvent(
            pointer: 15,
            position: editStart.translate(12.0 * i, -10.0 * i),
            delta: const Offset(12, -10),
          ),
        );
      }
      await pointer(
        const PointerUpEvent(pointer: 15, position: Offset(324, 280)),
      );
      await capture('TradeLab-drawing-edited');
      require(
        jsonEncode(state()) == jsonEncode(editBefore),
        'Editing panned the viewport',
      );
      await tap(16, tool('Delete selected drawing'));
      await capture('TradeLab-drawing-deleted');

      const swipe = Offset(420, 420);
      const startTime = Duration(seconds: 2);
      await pointer(
        const PointerDownEvent(
          pointer: 17,
          position: swipe,
          timeStamp: startTime,
        ),
      );
      for (var i = 1; i <= 8; i++) {
        await pointer(
          PointerMoveEvent(
            pointer: 17,
            position: swipe.translate(10.0 * i, 0),
            delta: const Offset(10, 0),
            timeStamp: startTime + Duration(milliseconds: 10 * i),
          ),
        );
      }
      await pointer(
        PointerUpEvent(
          pointer: 17,
          position: Offset(500, 420),
          timeStamp: startTime + Duration(milliseconds: 83),
        ),
      );
      final released = state();
      await Future<void>.delayed(const Duration(milliseconds: 140));
      await frame();
      final inertial = state();
      require(
        inertial['scroll_bars']! > released['scroll_bars']!,
        'Missing horizontal inertia',
      );
      require(
        inertial['spacing'] == released['spacing'] &&
            inertial['price_minimum'] == released['price_minimum'],
        'Inertia changed scale',
      );
      const interrupt = Offset(440, 420);
      await pointer(const PointerDownEvent(pointer: 18, position: interrupt));
      final stopped = state();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      await frame();
      require(
        jsonEncode(state()) == jsonEncode(stopped),
        'Touch failed to stop inertia',
      );
      await pointer(const PointerCancelEvent(pointer: 18, position: interrupt));
      result.addAll({
        'edit_viewport_unchanged': true,
        'fling_release_bars': released['scroll_bars'],
        'fling_later_bars': inertial['scroll_bars'],
        'fling_interrupted_bars': stopped['scroll_bars'],
        'fling_same_scale': true,
      });
    }
  }
  final evidence = File('${directory.path}/gesture-states.json');
  require(!evidence.existsSync(), 'Refusing to replace gesture state');
  evidence.writeAsStringSync(
    jsonEncode({
      'scope': 'Linux Flutter host logical-pointer injection; no Android frame/FPS result',
      'viewport': [screenshot.width, screenshot.height],
      'raster_dpr': rasterDpr,
      'ohlc_source_sha256': manifest['source_sha256'],
      'state': result,
    }),
    flush: true,
  );
  print(
    'Stage33 isolated full viewports and controlled Flutter gestures captured.',
  );
  exit(0);
}
