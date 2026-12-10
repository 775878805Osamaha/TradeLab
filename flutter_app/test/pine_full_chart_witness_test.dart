import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_axis_ticks.dart';
import 'package:tradelab_flutter/chart/chart_panel_settings.dart';
import 'package:tradelab_flutter/chart/chart_scale_settings.dart';
import 'package:tradelab_flutter/chart/chart_series_renderer.dart';
import 'package:tradelab_flutter/chart/chart_source_time_grid.dart';
import 'package:tradelab_flutter/chart/chart_symbol_settings.dart';
import 'package:tradelab_flutter/chart/chart_time_ruler.dart';
import 'package:tradelab_flutter/chart/chart_type_sheet.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_overlay.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';

const sourceName = 'test/fixtures/pine_stage17_chart_witness.json';
const plotPanel = ChartPanelSettings(
  verticalGridVisible: true,
  horizontalGridVisible: true,
);
const symbols = ChartSymbolSettings(
  colorByPreviousClose: false,
  timeZone: ChartTimeZone.utc,
);

final class ChartWitness {
  ChartWitness._(this.bytes, this.json, this.candles, this.result);

  factory ChartWitness.read() {
    final bytes = File(sourceName).readAsBytesSync();
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    final candles = (json['rows'] as List<Object?>)
        .map((value) {
          final row = value as List<Object?>;
          return PineChartCandle(
            TradeCandle(
              (row[2] as num).toDouble(),
              (row[3] as num).toDouble(),
              (row[4] as num).toDouble(),
              (row[5] as num).toDouble(),
              sourceVolume: (row[6] as num).toDouble(),
            ),
            row[0] as int,
            row[1] as int,
          );
        })
        .toList(growable: false);
    return ChartWitness._(
      bytes,
      json,
      candles,
      PineResult.fromWire(json['result'], expectedMode: PineMode.historical),
    );
  }

  final Uint8List bytes;
  final Map<String, Object?> json;
  final List<PineChartCandle> candles;
  final PineResult result;

  Map<String, Object?> get config => json['config'] as Map<String, Object?>;
  Map<String, Object?> get context => json['context'] as Map<String, Object?>;
  double setting(String name) => (config[name] as num).toDouble();
  double get width => setting('width');
  double get height => setting('height');
  double get priceHeight => height - setting('ruler_height');
  double get plotWidth => width - setting('axis_width');
  ChartPriceScale get scale =>
      ChartPriceScale(setting('price_min'), setting('price_max'), priceHeight);
  ChartViewport get viewport => ChartViewport(
    barWidth: setting('bar_width'),
    rightMarginBars: setting('right_margin_bars'),
  );
  List<int> get times => candles.map((row) => row.openUtcMs).toList();
}

// Uses the stable chart components as an isolated witness. The enclosing
// axes and grid composition are intentionally separate from the screen route.
final class WitnessBasePainter extends CustomPainter {
  WitnessBasePainter(this.fixture, this.viewport, this.dark);
  final ChartWitness fixture;
  final ChartViewport viewport;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final width = fixture.plotWidth;
    final height = size.height;
    final area = Rect.fromLTWH(0, 0, width, height);
    final ink = Color(plotPanel.resolvedAxisInk(dark));
    final grid = Paint()
      ..color = Color(plotPanel.resolvedGrid(0xffeeeeee, dark))
      ..strokeWidth = 1;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color(plotPanel.resolvedBackground(dark)),
    );
    canvas.save();
    canvas.clipRect(area);
    final ticks = ChartAxisTicks.forScale(fixture.scale).toList();
    for (final value in ticks) {
      final y = fixture.scale.y(value);
      canvas.drawLine(Offset(0, y), Offset(width, y), grid);
    }
    for (final mark in ChartSourceTimeGrid.verified(
      viewport: viewport,
      plotWidth: width,
      candleCount: fixture.candles.length,
      timestamps: fixture.times,
    )) {
      canvas.drawLine(Offset(mark.x, 0), Offset(mark.x, height), grid);
    }
    final visible = viewport.visibleIndices(
      plotWidth: width,
      candleCount: fixture.candles.length,
      overdraw: 1,
    );
    ChartSeriesRenderer.paint(
      canvas,
      ChartKind.hollowCandles,
      fixture.candles.map((row) => row.candle).toList(),
      viewport,
      fixture.scale,
      symbols,
      width,
      visible.$1,
      visible.$2,
    );
    canvas.restore();
    canvas.drawLine(Offset(width, 0), Offset(width, height), grid);
    for (final price in ticks) {
      final y = fixture.scale.y(price);
      final label = TextPainter(
        text: TextSpan(
          text: price.toStringAsFixed(1),
          style: TextStyle(color: ink, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (y >= label.height / 2 && y <= height - label.height / 2) {
        label.paint(canvas, Offset(width + 5, y - label.height / 2));
      }
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(WitnessBasePainter oldDelegate) =>
      viewport != oldDelegate.viewport || dark != oldDelegate.dark;
}

final class FullWitness extends StatelessWidget {
  const FullWitness({
    super.key,
    required this.fixture,
    required this.viewport,
    required this.dark,
    required this.frame,
  });

  final ChartWitness fixture;
  final ChartViewport viewport;
  final bool dark;
  final PineChartFrame frame;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: fixture.width,
    height: fixture.height,
    child: Column(
      children: [
        SizedBox(
          width: fixture.width,
          height: fixture.priceHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: WitnessBasePainter(fixture, viewport, dark)),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: fixture.plotWidth,
                  height: fixture.priceHeight,
                  child: PineChartOverlay(frame: frame),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          width: fixture.width,
          height: ChartTimeRulerPainter.height,
          child: CustomPaint(
            painter: ChartTimeRulerPainter(
              viewport: viewport,
              candleCount: fixture.candles.length,
              timestamps: fixture.times,
              timeframe: fixture.context['timeframe'] as String,
              rangeMode: false,
              panel: plotPanel,
              scaleSettings: const ChartScaleSettings(),
              symbolSettings: symbols,
              dark: dark,
            ),
          ),
        ),
      ],
    ),
  );
}

void main() {
  final fixture = ChartWitness.read();
  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('calibrated chart-size Pine witness $theme', (tester) async {
      final viewport = fixture.viewport;
      final frame = PineChartFrame.project(
        result: fixture.result,
        revealed: fixture.candles,
        viewport: viewport,
        priceScale: fixture.scale,
        plotWidth: fixture.plotWidth,
      );
      expect(frame.drawings.length, 3);
      expect(frame.fills.map((mark) => mark.barIndex), [6, 29]);
      expect(frame.plots.where((point) => point.y != null).length, 44);
      expect(frame.equity.length, 48);
      expect(frame.drawings.first.x1, 133.5);
      expect(frame.drawings.first.x2, 562.5);
      expect(frame.drawings.first.y1, closeTo(50.66667, 1e-5));

      Future<({Uint8List png, Uint8List rgba, int width, int height})>
      capture() async {
        final boundary = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: boundary,
                child: FullWitness(
                  fixture: fixture,
                  viewport: viewport,
                  dark: dark,
                  frame: frame,
                ),
              ),
            ),
          ),
        );
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final imageBytes = await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          try {
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final rgba = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return (
              png: Uint8List.sublistView(png),
              rgba: Uint8List.sublistView(rgba),
              width: image.width,
              height: image.height,
            );
          } finally {
            image.dispose();
          }
        });
        expect(imageBytes, isNotNull);
        return imageBytes!;
      }

      final first = await capture();
      final second = await capture();
      expect((first.width, first.height), (760, 480));
      expect(first.rgba.length, 760 * 480 * 4);
      expect(sha256.convert(first.rgba), sha256.convert(second.rgba));
      int pixel(int x, int y) =>
          ByteData.sublistView(first.rgba).getUint32((y * 760 + x) * 4);
      const line = 0x00bdccff;
      // An interior dash and a verified gap in the known first dash period.
      expect(pixel(136, 50), line);
      expect(pixel(141, 50), isNot(line));
      // Empty area of the price ruler verifies the theme background.
      expect(pixel(755, 3), dark ? 0x131722ff : 0xffffffff);

      final directory = Platform.environment['TRADELAB_CHART_WITNESS_DIR'];
      if (directory != null) {
        final exported = await tester.runAsync(() async {
          final target = await Directory(directory).create(recursive: true);
          final file = 'pine-stage17-chart-$theme.png';
          await File('${target.path}/$file').writeAsBytes(first.png);
          final started = fixture.candles.first.openUtcMs;
          final ended = fixture.candles.last.closeUtcMs;
          final receipt = {
            'scope': 'isolated Flutter chart witness; synthetic OHLC',
            'origin': 'TradeLab',
            'file': file,
            'sha256': sha256.convert(first.png).toString(),
            'crop': [0, 0, first.width, first.height],
            'calibration': {
              'symbol': fixture.context['symbol'],
              'timeframe': fixture.context['timeframe'],
              'theme': theme,
              'timezone': fixture.config['timezone'],
              'price_min': fixture.config['price_min'],
              'price_max': fixture.config['price_max'],
              'price_scale': 'linear',
              'start_utc': DateTime.fromMillisecondsSinceEpoch(
                started,
                isUtc: true,
              ).toIso8601String(),
              'end_utc': DateTime.fromMillisecondsSinceEpoch(
                ended,
                isUtc: true,
              ).toIso8601String(),
              'pane_width': first.width,
              'pane_height': first.height,
              'device_pixel_ratio': 1,
              'data_sha256': fixture.json['data_sha256'],
              'configuration_sha256': fixture.json['configuration_sha256'],
            },
            'fixture_sha256': sha256.convert(fixture.bytes).toString(),
            'engine_output_sha256': fixture.result.outputSha256,
            'source_sha256': fixture.result.sourceSha256,
            'rgba_sha256': sha256.convert(first.rgba).toString(),
            'repeat_rgba_sha256': sha256.convert(second.rgba).toString(),
            'native_tradingview_parity': false,
          };
          await File('${target.path}/pine-stage17-chart-$theme.json')
              .writeAsString(
                '${const JsonEncoder.withIndent('  ').convert(receipt)}\n',
              );
          return true;
        });
        expect(exported, isTrue);
      }
    });
  }
}
