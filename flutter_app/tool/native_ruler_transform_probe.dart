// Private QA only: run the same pure Dart transforms the chart uses.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'native_ruler_calibration.dart';

Map<String, Object?> read(File file) {
  if (file.lengthSync() > 2 * 1024 * 1024) {
    throw const FormatException('Private probe input exceeds QA bound');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

void main(List<String> args) {
  if (args.length != 2) {
    throw const FormatException('Usage: candidate.json native-ruler-fit.json');
  }
  final candidate = read(File(args.first));
  final ruler = read(File(args.last));
  final data = candidate['data_sha256'] as String;
  final dimensions = (candidate['native_dimensions'] as List).cast<int>();
  final rows = candidate['rows'] as List;
  final projected = ruler['candles'] as List;
  if (rows.length != projected.length ||
      rows.isEmpty ||
      rows.length > 2000 ||
      dimensions.length != 2 ||
      candidate['fixture_origin'] != 'private_tradingview_viewport') {
    throw const FormatException(
      'Probe inputs do not describe the same viewport',
    );
  }
  final model = NativeRulerCalibration.read(
    File(args.last),
    data,
    dimensions[0],
    dimensions[1],
  );
  final viewport = model.viewport(rows.length);
  final scale = model.priceScale;
  var maxX = 0.0, maxY = 0.0;
  for (var i = 0; i < rows.length; i++) {
    final expected = projected[i] as Map;
    final row = rows[i] as List;
    if (expected['bar_index'] != i || row.length != 7) {
      throw const FormatException('Probe candle is not in original order');
    }
    final x = viewport.chartX(
      index: i,
      candleCount: rows.length,
      plotWidth: model.plotRight,
    );
    final high = scale.y(double.parse(row[3] as String));
    final low = scale.y(double.parse(row[4] as String));
    final body = [
      scale.y(double.parse(row[2] as String)),
      scale.y(double.parse(row[5] as String)),
    ]..sort();
    maxX = math.max(maxX, (x - (expected['center_x'] as num)).abs());
    final nativeBody = expected['body_range_y'] as List;
    for (final (actual, coordinate) in <(double, Object?)>[
      (high, expected['high_y']),
      (low, expected['low_y']),
      (body[0], nativeBody[0]),
      (body[1], nativeBody[1]),
    ]) {
      maxY = math.max(maxY, (actual - (coordinate as num)).abs());
    }
  }
  if (!maxX.isFinite || !maxY.isFinite || math.max(maxX, maxY) > 1e-8) {
    throw StateError(
      'TradeLab projection differs from the calibrated convention',
    );
  }
  stdout.writeln(
    jsonEncode({
      'scope': 'actual chart coordinate code vs approximate ruler model, not a PNG comparison',
      'data_sha256': data,
      'bars': rows.length,
      'x_positions': rows.length,
      'price_coordinates': rows.length * 4,
      'max_x_residual_px': maxX,
      'max_y_residual_px': maxY,
      'native_raster_compared': false,
    }),
  );
}
