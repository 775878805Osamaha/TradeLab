import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

/// Standalone private headless renderer for Flutter's local Linux test engine.
Future<void> main(List<String> args) async {
  if (args.length > 1) {
    throw ArgumentError("expected private render-input.json");
  }
  final input = args.isEmpty ? 'render-input.json' : args.single;
  final manifest = File(input);
  final spec = jsonDecode(await manifest.readAsString()) as Map;
  final source = File('${manifest.parent.path}/${spec['source']}');
  final bytes = await source.readAsBytes();
  require(sha256.convert(bytes).toString(), spec['source_sha256']);
  final rows = const LineSplitter()
      .convert(utf8.decode(bytes))
      .map((line) => line.split(','))
      .toList();
  require(rows.removeAt(0), [
    'utc_time',
    'open',
    'high',
    'low',
    'close',
    'displayed_volume',
  ]);
  require(rows.length, 61);
  final start = DateTime.utc(2026, 12, 10, 17, 15);
  for (var i = 0; i < rows.length; i++) {
    final at = start.add(Duration(minutes: i * 5));
    String pad(int value) => value.toString().padLeft(2, '0');
    require(rows[i].length, 6);
    require(rows[i][0], '${pad(at.hour)}:${pad(at.minute)}');
  }

  for (final entry in (spec['captures'] as List).cast<Map>()) {
    final native = jsonDecode(
      await File('${manifest.parent.path}/${entry['calibration']}')
          .readAsString(),
    ) as Map;
    final fit = native['viewport'] as Map;
    final plot = (fit['plot_box'] as List).cast<int>();
    final (left, top, right, bottom) = (plot[0], plot[1], plot[2], plot[3]);
    final width = (right - left).toDouble();
    final height = (bottom - top).toDouble();
    final size = ui.Size(width, height);
    final steps = (fit['open_utc_ms'] as List).cast<int>().map((ms) {
      final from = ms - start.millisecondsSinceEpoch;
      require(from % 300000, 0);
      return from ~/ 300000;
    }).toList();
    final candles = rows
        .sublist(steps[0], steps[1] + 1)
        .map((row) {
          final values = row.sublist(1, 5).map(double.parse).toList();
          final (o, h, l, c) = (values[0], values[1], values[2], values[3]);
          require(values.every((n) => n.isFinite), isTrue);
          require(h >= o && h >= c && l <= o && l <= c, isTrue);
          return TradeCandle(o, h, l, c);
        })
        .toList(growable: false);
    require(candles.length, fit['candles_across_plot']);
    final pitch = (fit['bar_spacing_px'] as num).toDouble();
    final last = (fit['last_center_x'] as num).toDouble() - left;
    final viewport = ChartViewport(
      barWidth: pitch,
      scrollBars: (last - width) / pitch + .5,
    );
    require(
      viewport.chartX(index: 0, plotWidth: width, candleCount: candles.length),
      closeTo((fit['first_center_x'] as num).toDouble() - left, 1e-8),
    );
    final yOrigin = (fit['price_fit_origin_y'] as num).toDouble();
    final ySlope = (fit['price_fit_px_per_unit'] as num).toDouble();
    final scale = ChartPriceScale(
      (bottom - yOrigin) / ySlope,
      (top - yOrigin) / ySlope,
      height,
    );
    final theme = fit['theme'];
    require(theme == 'light' || theme == 'dark', isTrue);
    for (final label in ['default', 'snapped', 'wick-floor']) {
      final snapped = label != 'default';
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
        nativeRaster: snapped,
        nativeLowerWickFloor: label == 'wick-floor',
      ).paint(canvas, size);
      final drawing = picture.endRecording();
      final image = await drawing.toImage(width.toInt(), height.toInt());
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          '${manifest.parent.path}/TradeLab-${entry['name']}-$label.png',
        );
        require(await file.exists(), isFalse);
        await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
      } finally {
        image.dispose();
        drawing.dispose();
      }
    }
  }
  print('Stage31 isolated painter rendered four captures, three modes each.');
  exit(0); // The standalone headless engine runs with --run-forever.
}

typedef Check = bool Function(Object? value);
Check closeTo(double target, double tolerance) =>
    (value) => value is num && (value - target).abs() <= tolerance;
const bool isTrue = true;
const bool isFalse = false;

void require(Object? actual, Object? expected) {
  final passed = expected is Check
      ? expected(actual)
      : actual is List && expected is List
      ? jsonEncode(actual) == jsonEncode(expected)
      : actual == expected;
  if (!passed) throw StateError('Private input or renderer invariant failed.');
}
