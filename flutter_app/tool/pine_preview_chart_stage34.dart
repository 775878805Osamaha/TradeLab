// Linux host witness; feed with quant_lab Stage 34 wire generator.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

class _Binding extends WidgetsFlutterBinding {
  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) =>
      const ViewConfiguration(
        logicalConstraints: BoxConstraints.tightFor(width: 393, height: 540),
        physicalConstraints: BoxConstraints.tightFor(width: 786, height: 1080),
        devicePixelRatio: 2,
      );
}

BuildContext paneContext(BuildContext root) {
  Element? found;
  void walk(Element e) {
    if (e.widget is PineViewportGesturePane) found = e;
    e.visitChildren(walk);
  }

  walk(root as Element);
  return found ?? (throw StateError('missing actual workspace viewport'));
}

void _require(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<void> main(List<String> args) async {
  final binding = _Binding();
  final wire = (jsonDecode(
    File(args.isEmpty ? 'wire.json' : args.single).readAsStringSync(),
  ) as Map).cast<String, Object?>();
  final rows = <PineChartCandle>[
    for (var i = 0; i < 25; i++)
      PineChartCandle(
        TradeCandle(
          100 + i.toDouble(),
          104 + i.toDouble(),
          95 + i.toDouble(),
          (i.isOdd ? 103 : 97) + i.toDouble(),
          sourceVolume: 1,
        ),
        60000 * i,
        60000 * (i + 1),
      ),
  ];
  const scale = ChartPriceScale(90, 130, 150);
  const viewport = ChartViewport(barWidth: 8);
  PineChartFrame frame(Map<String, Object?> wire) => PineChartFrame.project(
    result: PineResult.fromWire(wire, expectedMode: PineMode.historical),
    revealed: rows,
    viewport: viewport,
    priceScale: scale,
    plotWidth: 240,
  );
  final v6 = frame((wire['v6'] as Map).cast());
  final v5 = frame((wire['v5'] as Map).cast());
  final ema = v6.plots.where((p) => p.title == 'EMA').toList();
  _require(
    ema[23].argb == 0xfff500d2 &&
        ema[22].argb == 0x802196f3 &&
        ema[24].argb == null,
    'Pine v6 dynamic opacity/red/null',
  );
  _require(v5.plots.every((p) => p.argb == 0xffff5252), 'Pine v5 constant red');
  _require(
    v6.plots
        .where((p) => p.title != 'EMA')
        .every((p) => p.argb == pinePreviewDefaultPlotArgb),
    'default/ambiguous plots',
  );
  final root = GlobalKey();
  final overlay = GlobalKey();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 240,
            height: 150,
            child: RepaintBoundary(
              key: overlay,
              child: ColoredBox(
                color: Colors.white,
                child: PineChartOverlay(frame: v6),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await binding.endOfFrame;
  final raster =
      await (overlay.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage(pixelRatio: 2);
  final rgba = (await raster.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  var magenta = 0;
  for (var i = 0; i < rgba.lengthInBytes; i += 4) {
    if (rgba.getUint8(i) == 245 &&
        rgba.getUint8(i + 1) == 0 &&
        rgba.getUint8(i + 2) == 210)
      magenta++;
  }
  _require(magenta > 0, 'engine ARGB does not appear in raster');
  raster.dispose();

  for (final dark in [false, true]) {
    runApp(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          body: RepaintBoundary(
            key: root,
            child: PineWorkspaceChart(
              lanes: const [],
              historicalCandles: rows,
              fillAvailableSpace: true,
              navigationWitness: true,
              fullWitnessLabel: 'SYNTH:QA · 1m',
            ),
          ),
        ),
      ),
    );
    await binding.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await binding.endOfFrame;
    final pane = paneContext(root.currentContext!).widget as PineViewportGesturePane;
    final bounded =
        root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    _require(
      pane.candles.length == rows.length &&
          pane.witnessStyle?.reserveCompactLegend == true &&
          bounded.size == const Size(393, 540),
      'chart is not filling provider view',
    );
    PineWorkspaceCandlePainter? painter;
    void findCandles(Element e) {
      final w = e.widget;
      if (w is CustomPaint && w.painter is PineWorkspaceCandlePainter) {
        painter = w.painter! as PineWorkspaceCandlePainter;
      }
      e.visitChildren(findCandles);
    }
    findCandles(root.currentContext! as Element);
    final y = painter!.scale.prepareYForFrame();
    _require(y(128) > 66 && y(95) < painter!.scale.height,
        'visible candle extrema must neither hit the legend nor clip');
    final background = Theme.of(paneContext(root.currentContext!)).brightness;
    _require(background == (dark ? Brightness.dark : Brightness.light),
        'theme did not settle');
    final image = await bounded.toImage(pixelRatio: 2);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('workspace-${dark ? 'dark' : 'light'}.png')
          .writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }
  stdout.writeln(
    jsonEncode({
      'dynamic_v6': true,
      'constant_v5': true,
      'fallback_ambiguity': true,
      'actual_plot_color_pixels': magenta,
      'bare_candles_bounded_393x540': true,
      'themes': 2,
    'candle_extrema_clear_ohlc_band': true,
    }),
  );
  exit(0);
}
