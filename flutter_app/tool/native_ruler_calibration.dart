import 'dart:convert';
import 'dart:io';

import '../lib/chart/chart_viewport.dart';

/// A fitted ruler is reported as approximate; it cannot declare a match.
final class NativeRulerCalibration {
  const NativeRulerCalibration(
    this.plotRight,
    this.plotBottom,
    this.barSpacing,
    this.firstCenter,
    this.priceMin,
    this.priceMax,
  );

  factory NativeRulerCalibration.read(
    File file,
    String dataHash,
    int width,
    int height, {
    double rulerHeight = 24,
  }) {
    if (file.lengthSync() > 2 * 1024 * 1024) {
      throw const FormatException('Private calibration exceeds QA bounds');
    }
    final value = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final box = value['plot_box'];
    final time = value['time_fit'];
    final price = value['price_fit'];
    if (value['status'] != 'native_ruler_fit_diagnostic_only' ||
        value['pixel_parity_eligible'] != false ||
        value['data_sha256'] != dataHash ||
        box is! List ||
        box.length != 4 ||
        box.any((v) => v is! int) ||
        (box[0] as int) < 0 ||
        (box[0] as int) > 1 ||
        (box[1] as int) < 0 ||
        (box[1] as int) > 1 ||
        (box[2] as int) <= 30 ||
        (box[2] as int) >= width ||
        (box[3] as int) <= 30 ||
        (box[3] as int) > height - rulerHeight ||
        time is! Map ||
        price is! Map) {
      throw const FormatException('Unknown native geometry calibration');
    }
    double finite(Object? number) {
      if (number is! num || !number.isFinite) {
        throw const FormatException('Non-finite native geometry calibration');
      }
      return number.toDouble();
    }

    final barSpacing = finite(time['slope']);
    final first = finite(time['origin']);
    final slope = finite(price['slope']);
    final origin = finite(price['origin']);
    final right = finite(box[2]);
    final bottom = finite(box[3]);
    if (barSpacing < 1.5 ||
        first.abs() > barSpacing ||
        slope >= 0 ||
        finite(time['max_residual']).abs() > 1.25 ||
        finite(price['max_residual']).abs() > 1.25) {
      throw const FormatException('Out-of-scope native ruler calibration');
    }
    return NativeRulerCalibration(
      right,
      bottom,
      barSpacing,
      first,
      (bottom - origin) / slope,
      -origin / slope,
    );
  }

  double scrollFor(int candleCount) =>
      candleCount - .5 + (firstCenter - plotRight) / barSpacing;

  final double plotRight,
      plotBottom,
      barSpacing,
      firstCenter,
      priceMin,
      priceMax;
}

extension NativePlotTransforms on NativeRulerCalibration {
  ChartViewport viewport(int candleCount) =>
      ChartViewport(barWidth: barSpacing, scrollBars: scrollFor(candleCount));
  ChartPriceScale get priceScale =>
      ChartPriceScale(priceMin, priceMax, plotBottom);
}
