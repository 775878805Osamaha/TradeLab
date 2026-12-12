import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_time_ruler.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

import '../tool/native_ruler_calibration.dart';
import 'pine_full_chart_witness_test.dart'
    show FullWitness, WitnessViewport, loadWitnessFonts;

/// Data-identical candidate; supports local autoscale or a diagnostic fit
/// to observed native grid marks. Neither mode is a pixel-parity gate.
final class PrivateCandidate implements WitnessViewport {
  PrivateCandidate({
    required this.candles,
    required this.width,
    required this.height,
    required this.timeframe,
    required this.dataSha256,
    this.geometry,
  });

  factory PrivateCandidate.read(File input, {File? calibration}) {
    final bytes = input.readAsBytesSync();
    if (bytes.length > 2 * 1024 * 1024) {
      throw const FormatException('Private candidate exceeds QA bounds');
    }
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    final frame = raw['resolution_minutes'];
    final dims = raw['native_dimensions'];
    final rows = raw['rows'];
    if (raw['version'] != 1 ||
        raw['fixture_origin'] != 'private_tradingview_viewport' ||
        raw['images_matched'] != false ||
        raw['viewport_matched'] != false ||
        frame is! int ||
        frame < 1 ||
        frame > 1440 ||
        dims is! List ||
        dims.length != 2 ||
        dims.any((v) => v is! int || v < 140 || v > 1440) ||
        rows is! List ||
        rows.isEmpty ||
        rows.length > 2000) {
      throw const FormatException('Unknown private candidate receipt');
    }
    final dataHash = sha256.convert(utf8.encode(jsonEncode(rows))).toString();
    if (raw['data_sha256'] != dataHash) {
      throw const FormatException(
        'Private candle/precision fingerprint differs',
      );
    }
    final candles = <PineChartCandle>[];
    int? priorClose;
    final stride = frame * 60000;
    for (final rawRow in rows) {
      if (rawRow is! List ||
          rawRow.length != 7 ||
          rawRow[0] is! int ||
          rawRow[1] is! int ||
          (priorClose != null && rawRow[0] != priorClose) ||
          (rawRow[1] as int) - (rawRow[0] as int) != stride ||
          rawRow.sublist(2).any((v) => v is! String)) {
        throw const FormatException('Malformed private candle');
      }
      final values = rawRow
          .sublist(2)
          .cast<String>()
          .map(double.parse)
          .toList();
      final close = rawRow[1] as int;
      final row = PineChartCandle(
        TradeCandle(
          values[0],
          values[1],
          values[2],
          values[3],
          sourceVolume: values[4],
        ),
        rawRow[0] as int,
        close,
      );
      row.toPineBar();
      candles.add(row);
      priorClose = close;
    }
    return PrivateCandidate(
      candles: List.unmodifiable(candles),
      width: (dims[0] as int).toDouble(),
      height: (dims[1] as int).toDouble(),
      timeframe: '$frame',
      dataSha256: dataHash,
      geometry: calibration == null
          ? null
          : NativeRulerCalibration.read(
              calibration,
              dataHash,
              dims[0] as int,
              dims[1] as int,
            ),
    );
  }

  @override
  final List<PineChartCandle> candles;
  @override
  final double width, height;
  @override
  final String timeframe;
  final String dataSha256;
  final NativeRulerCalibration? geometry;

  @override
  double get plotWidth =>
      geometry?.plotRight ?? width - ChartTimeRulerPainter.axisWidth;
  @override
  double get priceHeight =>
      geometry?.plotBottom ?? height - ChartTimeRulerPainter.height;
  @override
  List<int> get times => candles.map((row) => row.openUtcMs).toList();
  ChartViewport get viewport {
    final native = geometry;
    return native == null
        ? ChartViewport(barWidth: plotWidth / candles.length)
        : ChartViewport(
            barWidth: native.barSpacing,
            scrollBars: native.scrollFor(candles.length),
          );
  }

  @override
  ChartPriceScale get scale {
    final native = geometry;
    if (native != null) {
      return ChartPriceScale(native.priceMin, native.priceMax, priceHeight);
    }
    return ChartPriceScale.visible(
      candles.map((row) => row.candle).toList(),
      viewport,
      plotWidth,
      priceHeight,
    );
  }
}

void main() {
  final input = Platform.environment['TRADELAB_PRIVATE_CANDLE_WITNESS'];
  final output = Platform.environment['TRADELAB_PRIVATE_CANDIDATE_OUTPUT'];
  final snap = Platform.environment['TRADELAB_PRIVATE_SNAP_THIN_WICKS'] == '1';
  final compact =
      Platform.environment['TRADELAB_PRIVATE_COMPACT_THIN_CANDLES'] == '1';
  final calibration = Platform.environment['TRADELAB_PRIVATE_RULER_FIT'];
  final theme =
      Platform.environment['TRADELAB_PRIVATE_CANDIDATE_THEME'] ?? 'light';
  testWidgets('same-OHLC local chart candidate (not parity)', (tester) async {
    expect(['light', 'dark'], contains(theme));
    expect(compact && snap, false, reason: 'Isolate the two interventions');
    final image = await tester.runAsync(() async {
      final source = PrivateCandidate.read(
        File(input!),
        calibration: calibration == null ? null : File(calibration),
      );
      await loadWitnessFonts();
      return source;
    });
    expect(image, isNotNull);
    final chart = image!;
    final fit = chart.geometry;
    if (fit != null) {
      for (var i = 0; i < chart.candles.length; i++) {
        expect(
          chart.viewport.chartX(
            index: i,
            candleCount: chart.candles.length,
            plotWidth: chart.plotWidth,
          ),
          closeTo(fit.firstCenter + i * fit.barSpacing, 1e-9),
        );
      }
      expect(chart.scale.y(fit.priceMax), closeTo(0, 1e-9));
      expect(chart.scale.y(fit.priceMin), closeTo(chart.priceHeight, 1e-9));
    }
    final boundary = GlobalKey();
    tester.view.physicalSize = Size(chart.width, chart.height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundary,
          child: ColoredBox(
            color: theme == 'dark' ? const Color(0xff131722) : Colors.white,
            child: FullWitness(
              fixture: chart,
              viewport: chart.viewport,
              dark: theme == 'dark',
              chartKind: ChartKind.candles,
              snapThinWicks: snap,
              compactThinCandles: compact,
              decimalPlaces: fit == null ? null : 2,
            ),
          ),
        ),
      ),
    );
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final written = await tester.runAsync(() async {
      final snapshot = await render.toImage(pixelRatio: 1);
      try {
        if (snapshot.width != chart.width || snapshot.height != chart.height) {
          throw const FormatException(
            'Candidate size differs from the native crop',
          );
        }
        final raw = (await snapshot.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final colors = [0, 0];
        for (var y = 0; y < chart.priceHeight.floor(); y++) {
          for (var x = 0; x < chart.plotWidth.floor(); x++) {
            final index = (y * snapshot.width + x) * 4;
            final r = raw.getUint8(index);
            final g = raw.getUint8(index + 1);
            final b = raw.getUint8(index + 2);
            if (g - r > 38 && b - r > 25) colors[0]++;
            if (r - g > 45 && r - b > 45) colors[1]++;
          }
        }
        if (colors.any((count) => count < chart.candles.length)) {
          throw const FormatException(
            'Filled candidate omitted candlestick pixels',
          );
        }
        final rgb = await snapshot.toByteData(format: ui.ImageByteFormat.png);
        if (rgb == null) throw const FormatException('Missing candidate PNG');
        final bytes = Uint8List.sublistView(rgb);
        final target = File(output!);
        if (await target.exists()) {
          throw const FormatException('Candidate output must be a new file');
        }
        await target.writeAsBytes(bytes, flush: true);
        final receipt = {
          'scope': 'same sealed OHLCV, no native pixel parity',
          'theme': theme,
          'approximate_ruler_fit': fit != null,
          'snap_thin_wicks': snap,
          'compact_thin_candles': compact,
          'chart_kind': 'filledCandles',
          'colored_plot_pixels': colors,
          'bar_spacing': chart.viewport.barWidth,
          'plot_width': chart.plotWidth,
          'plot_height': chart.priceHeight,
          'output_sha256': sha256.convert(bytes).toString(),
          'source_sha256': chart.dataSha256,
          'candles': chart.candles.length,
          'width': snapshot.width,
          'height': snapshot.height,
          'price_min': chart.scale.minimum,
          'price_max': chart.scale.maximum,
          'native_viewport_matched': false,
          'private_market_data': true,
        };
        await File('$output.json')
            .writeAsString(jsonEncode(receipt), flush: true);
        return true;
      } finally {
        snapshot.dispose();
      }
    });
    expect(written, true);
  }, skip: input == null || output == null);
}
