import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_axis_ticks.dart';
import 'package:tradelab_flutter/chart/chart_panel_settings.dart';
import 'package:tradelab_flutter/chart/chart_price_text_formatter.dart';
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

import 'isolated_filled_candle_witness.dart';

const sourceName = 'test/fixtures/pine_stage17_chart_witness.json';
const witnessFont = 'TradeLab Witness Sans';
const witnessFontAsset = 'test/fixtures/fonts/TradeLabWitnessSans-Regular.ttf';
const witnessFontSha256 =
    'ce4f19099e734d73d13920ae9632927c566e41cdc6770d2ab3e97981fce48258';
const witnessArabicFont = 'TradeLab Witness Arabic';
const witnessArabicFontAsset =
    'test/fixtures/fonts/TradeLabWitnessArabic-Regular.ttf';
const witnessArabicFontSha256 =
    '185689ecd71f152ef4fda68860ac4cab45a71373b5007b7052016816b9f02d95';
const plotPanel = ChartPanelSettings(
  verticalGridVisible: true,
  horizontalGridVisible: true,
);
const symbols = ChartSymbolSettings(
  colorByPreviousClose: false,
  timeZone: ChartTimeZone.utc,
);

abstract interface class WitnessViewport {
  List<PineChartCandle> get candles;
  double get width;
  double get height;
  double get priceHeight;
  double get plotWidth;
  ChartPriceScale get scale;
  String get timeframe;
  List<int> get times;
}

final class ChartWitness implements WitnessViewport {
  ChartWitness._(this.bytes, this.json, this.candles, this.result);

  factory ChartWitness.read() =>
      ChartWitness.parse(File(sourceName).readAsBytesSync());

  factory ChartWitness.parse(Uint8List bytes) {
    final parsed = jsonDecode(utf8.decode(bytes));
    if (parsed is! Map<String, Object?>) {
      throw const FormatException('Missing calibrated witness object');
    }
    final config = parsed['config'];
    final context = parsed['context'];
    final rows = parsed['rows'];
    const calibrated = <String, Object>{
      'width': 760,
      'height': 480,
      'axis_width': 61,
      'ruler_height': 24,
      'bar_width': 13,
      'right_margin_bars': 2,
      'price_min': 100,
      'price_max': 145,
      'timezone': 'UTC',
      'device_pixel_ratio': 1,
      'chart_kind': 'hollowCandles',
      'grid': 'fixed-price-and-calendar-time',
    };
    const execution = <String, Object>{
      'symbol': 'TRDLAB:QA',
      'timeframe': '1',
      'mode': 'historical',
      'statement_budget': 10000,
    };
    if (parsed['version'] != 1 ||
        parsed['fixture_origin'] != 'public_synthetic' ||
        !sameConfiguration(config, calibrated) ||
        !sameConfiguration(context, execution) ||
        rows is! List ||
        rows.length != 48) {
      throw const FormatException('Unknown calibration or context');
    }
    if (parsed['data_sha256'] != digest(rows) ||
        parsed['configuration_sha256'] != digest(config)) {
      throw const FormatException('Calibration or source bars changed');
    }
    final candles = <PineChartCandle>[];
    for (final (index, value) in rows.indexed) {
      if (value is! List ||
          value.length != 8 ||
          value[0] is! int ||
          value[1] is! int ||
          value[0] != 1767225600000 + index * 60000 ||
          (value[1] as int) - (value[0] as int) != 60000 ||
          value[7] is! bool ||
          value[7] != true ||
          value.sublist(2, 7).any((v) => v is! num || !v.isFinite)) {
        throw const FormatException('Invalid calibrated candle');
      }
      final prices = value.sublist(2, 7).cast<num>();
      final candle = PineChartCandle(
        TradeCandle(
          prices[0].toDouble(),
          prices[1].toDouble(),
          prices[2].toDouble(),
          prices[3].toDouble(),
          sourceVolume: prices[4].toDouble(),
        ),
        value[0] as int,
        value[1] as int,
      );
      candle.toPineBar(); // Validate geometry and data; no invented values.
      candles.add(candle);
    }
    final result = PineResult.fromWire(
      parsed['result'],
      expectedMode: PineMode.historical,
    );
    if (result.events.length != candles.length ||
        result.cursor['updates'] != candles.length ||
        result.cursor['last_committed_open_ms'] != candles.last.openUtcMs) {
      throw const FormatException(
        'Execution does not use the calibrated candles',
      );
    }
    for (final (index, event) in result.events.indexed) {
      final row = candles[index];
      final tick = event['tick'];
      if (event['time'] != row.openUtcMs ||
          event['time_close'] != row.closeUtcMs ||
          tick is! Map<String, Object?> ||
          tick['bar_index'] != index ||
          tick['confirmed'] != true) {
        throw const FormatException(
          'Execution event outside calibrated source',
        );
      }
    }
    return ChartWitness._(bytes, parsed, List.unmodifiable(candles), result);
  }

  static Object? canonical(Object? raw) {
    if (raw is List) return raw.map(canonical).toList();
    if (raw is! Map<String, Object?>) return raw;
    final keys = raw.keys.toList()..sort();
    return {for (final key in keys) key: canonical(raw[key])};
  }

  static String digest(Object? raw) =>
      sha256.convert(utf8.encode(jsonEncode(canonical(raw)))).toString();

  static bool sameConfiguration(Object? raw, Map<String, Object> expected) =>
      raw is Map<String, Object?> &&
      raw.length == expected.length &&
      expected.entries.every((entry) {
        final value = raw[entry.key];
        return value != null &&
            value.runtimeType == entry.value.runtimeType &&
            value == entry.value;
      });

  final Uint8List bytes;
  final Map<String, Object?> json;
  @override
  final List<PineChartCandle> candles;
  final PineResult result;

  Map<String, Object?> get config => json['config'] as Map<String, Object?>;
  Map<String, Object?> get context => json['context'] as Map<String, Object?>;
  double setting(String name) => (config[name] as num).toDouble();
  @override
  String get timeframe => context['timeframe'] as String;
  @override
  double get width => setting('width');
  @override
  double get height => setting('height');
  @override
  double get priceHeight => height - setting('ruler_height');
  @override
  double get plotWidth => width - setting('axis_width');
  @override
  ChartPriceScale get scale =>
      ChartPriceScale(setting('price_min'), setting('price_max'), priceHeight);
  ChartViewport get viewport => ChartViewport(
    barWidth: setting('bar_width'),
    rightMarginBars: setting('right_margin_bars'),
  );
  @override
  List<int> get times => candles.map((row) => row.openUtcMs).toList();
}

// Uses the stable chart components as an isolated witness. The enclosing
// axes and grid composition are intentionally separate from the screen route.
final class WitnessBasePainter extends CustomPainter {
  WitnessBasePainter(
    this.fixture,
    this.viewport,
    this.dark,
    this.chartKind,
    this.decimalPlaces,
    this.snapThinWicks,
    this.compactThinCandles,
  );
  final WitnessViewport fixture;
  final ChartViewport viewport;
  final bool dark;
  final ChartKind chartKind;
  final bool snapThinWicks, compactThinCandles;
  final int? decimalPlaces;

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
    final candles = fixture.candles.map((row) => row.candle).toList();
    if (chartKind == ChartKind.candles) {
      paintIsolatedFilledCandles(
        canvas: canvas,
        candles: candles,
        viewport: viewport,
        scale: fixture.scale,
        symbols: symbols,
        plotWidth: width,
        first: visible.$1,
        end: visible.$2,
        snapThinWicks: snapThinWicks,
        compactThinCandles: compactThinCandles,
      );
    } else {
      ChartSeriesRenderer.paint(
        canvas,
        chartKind,
        candles,
        viewport,
        fixture.scale,
        symbols,
        width,
        visible.$1,
        visible.$2,
      );
    }
    canvas.restore();
    canvas.drawLine(Offset(width, 0), Offset(width, height), grid);
    for (final price in ticks) {
      final y = fixture.scale.y(price);
      final label = TextPainter(
        text: TextSpan(
          text: decimalPlaces == null
              ? price.toStringAsFixed(1)
              : ChartPriceTextFormatter.price(price, decimalPlaces!),
          style: TextStyle(color: ink, fontSize: 10, fontFamily: witnessFont),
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
      viewport != oldDelegate.viewport ||
      dark != oldDelegate.dark ||
      chartKind != oldDelegate.chartKind ||
      snapThinWicks != oldDelegate.snapThinWicks ||
      compactThinCandles != oldDelegate.compactThinCandles ||
      decimalPlaces != oldDelegate.decimalPlaces ||
      fixture != oldDelegate.fixture;
}

final class FullWitness extends StatelessWidget {
  const FullWitness({
    super.key,
    required this.fixture,
    required this.viewport,
    required this.dark,
    this.frame,
    this.chartKind = ChartKind.hollowCandles,
    this.snapThinWicks = false,
    this.compactThinCandles = false,
    this.decimalPlaces,
  });

  final WitnessViewport fixture;
  final ChartViewport viewport;
  final bool dark;
  final PineChartFrame? frame;
  final ChartKind chartKind;
  final bool snapThinWicks, compactThinCandles;
  final int? decimalPlaces;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: fixture.width,
    height: fixture.height,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: fixture.width,
          height: fixture.priceHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: WitnessBasePainter(
                  fixture,
                  viewport,
                  dark,
                  chartKind,
                  decimalPlaces,
                  snapThinWicks,
                  compactThinCandles,
                ),
              ),
              if (frame case final witnessOverlay?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: fixture.plotWidth,
                    height: fixture.priceHeight,
                    child: PineChartOverlay(
                      frame: witnessOverlay,
                      labelFontFamily: witnessFont,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          width: fixture.plotWidth + ChartTimeRulerPainter.axisWidth,
          height: ChartTimeRulerPainter.height,
          child: CustomPaint(
            painter: ChartTimeRulerPainter(
              viewport: viewport,
              candleCount: fixture.candles.length,
              timestamps: fixture.times,
              timeframe: fixture.timeframe,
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

Future<void> loadWitnessFonts() async {
  final bytes = File(witnessFontAsset).readAsBytesSync();
  if (sha256.convert(bytes).toString() != witnessFontSha256) {
    throw const FormatException('Unknown witness glyph fixture');
  }
  // Bind the shared ruler's family inside this isolate only; do not change
  // application defaults, package fonts, or capture browser private data.
  for (final family in [witnessFont, 'Roboto']) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    double measure(String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontFamily: family, fontSize: 22),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    if (measure('WWWW') <= measure('iiii') * 1.5) {
      throw StateError('Calibrated font did not load: $family');
    }
  }
  final arabic = File(witnessArabicFontAsset).readAsBytesSync();
  if (sha256.convert(arabic).toString() != witnessArabicFontSha256) {
    throw const FormatException('Unknown Arabic glyph fixture');
  }
  await (FontLoader(
    witnessArabicFont,
  )..addFont(Future.value(ByteData.sublistView(arabic)))).load();
}

void main() {
  final fixture = ChartWitness.read();
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadWitnessFonts);

  test('isolated label shapes Arabic and preserves LTR price and time', () {
    const rtlStyle = TextStyle(fontFamily: witnessArabicFont, fontSize: 22);
    double width(String value) {
      final painter = TextPainter(
        text: TextSpan(text: value, style: rtlStyle),
        textDirection: TextDirection.rtl,
      )..layout();
      final result = painter.width;
      painter.dispose();
      return result;
    }

    final connected = width('سلام');
    final disconnected = width('س\u200cل\u200cا\u200cم');
    expect(connected, greaterThan(0));
    expect((connected - disconnected).abs(), greaterThan(1));
    const price = '123.45';
    const time = '12:30';
    const first = 'السعر ';
    const second = ' الوقت ';
    final mixed = TextPainter(
      text: const TextSpan(
        style: rtlStyle,
        children: [
          TextSpan(text: first),
          TextSpan(
            text: price,
            style: TextStyle(fontFamily: witnessFont),
          ),
          TextSpan(text: second),
          TextSpan(
            text: time,
            style: TextStyle(fontFamily: witnessFont),
          ),
        ],
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final priceBoxes = mixed.getBoxesForSelection(
      TextSelection(
        baseOffset: first.length,
        extentOffset: first.length + price.length,
      ),
    );
    final timeBoxes = mixed.getBoxesForSelection(
      TextSelection(
        baseOffset: first.length + price.length + second.length,
        extentOffset: first.length + price.length + second.length + time.length,
      ),
    );
    expect(priceBoxes, isNotEmpty);
    expect(timeBoxes, isNotEmpty);
    expect(
      priceBoxes.every((box) => box.direction == TextDirection.ltr),
      isTrue,
    );
    expect(
      timeBoxes.every((box) => box.direction == TextDirection.ltr),
      isTrue,
    );
    mixed.dispose();
  });

  test('witness refuses forged calibration and wrong confirmed source', () {
    Map<String, Object?> clone() =>
        jsonDecode(utf8.decode(fixture.bytes)) as Map<String, Object?>;
    final wrongViewport = clone();
    (wrongViewport['config'] as Map)['width'] = 755;
    wrongViewport['configuration_sha256'] = ChartWitness.digest(
      wrongViewport['config'],
    );
    expect(
      () => ChartWitness.parse(
        Uint8List.fromList(utf8.encode(jsonEncode(wrongViewport))),
      ),
      throwsFormatException,
    );
    final substituted = clone();
    final rows = substituted['rows'] as List;
    (rows[0] as List)[5] = 108.0;
    expect(
      () => ChartWitness.parse(
        Uint8List.fromList(utf8.encode(jsonEncode(substituted))),
      ),
      throwsFormatException,
    );
    final shifted = clone();
    final events = ((shifted['result'] as Map)['events'] as List);
    (events[0] as Map)['time'] = 0;
    expect(
      () => ChartWitness.parse(
        Uint8List.fromList(utf8.encode(jsonEncode(shifted))),
      ),
      throwsFormatException,
    );
  });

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
          final file = 'pine-stage18-chart-$theme.png';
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
            'anchors': {
              for (final drawing in frame.drawings) ...{
                'drawing:${drawing.id}:start': {
                  'kind': drawing.kind.name,
                  'x': drawing.x1,
                  'y': drawing.y1,
                },
                if (drawing.x2 != null && drawing.y2 != null)
                  'drawing:${drawing.id}:end': {
                    'kind': drawing.kind.name,
                    'x': drawing.x2,
                    'y': drawing.y2,
                  },
              },
              for (final (index, fill) in frame.fills.indexed)
                'fill:$index:${fill.barIndex}': {
                  'kind': 'simulated_fill',
                  'x': fill.x,
                  'y': fill.y,
                },
              for (final plot in frame.plots)
                if (plot.y != null)
                  'plot:${plot.title}:${plot.ordinal}:${plot.barIndex}': {
                    'kind': 'plot',
                    'x': plot.x,
                    'y': plot.y,
                  },
            },
            'font_asset_sha256': witnessFontSha256,
            'fixture_sha256': sha256.convert(fixture.bytes).toString(),
            'engine_output_sha256': fixture.result.outputSha256,
            'source_sha256': fixture.result.sourceSha256,
            'rgba_sha256': sha256.convert(first.rgba).toString(),
            'repeat_rgba_sha256': sha256.convert(second.rgba).toString(),
            'native_tradingview_parity': false,
          };
          await File('${target.path}/pine-stage18-chart-$theme.json')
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
