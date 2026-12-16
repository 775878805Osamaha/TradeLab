import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_witness_chrome.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

const _begin = 1764547200000;

Future<void> _capture(WidgetTester tester, String name) async {
  final output = Platform.environment['TRADELAB_RELATIVE_SCALE_RENDER'];
  if (output == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('pine-relative-capture')),
  );
  final png = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  Directory(output).createSync(recursive: true);
  File('$output/$name.png').writeAsBytesSync(png!);
}

void main() {
  final fonts = Platform.environment['TRADELAB_RELATIVE_SCALE_FONT_DIR'];
  setUpAll(() async {
    if (fonts == null) return;
    for (final name in ['NotoSans-Regular', 'NotoSansArabic-Regular']) {
      await (FontLoader(name)
            ..addFont(Future.value(ByteData.sublistView(
              File('$fonts/$name.ttf').readAsBytesSync(),
            ))))
          .load();
    }
  });

  for (final ar in [false, true]) {
    testWidgets('relative scale uses only visible confirmed raw closes ($ar)',
        (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final sourcePath =
          Platform.environment['TRADELAB_RELATIVE_PUBLIC_RECEIPT'];
      final public = sourcePath == null
          ? null
          : jsonDecode(File(sourcePath).readAsStringSync()) as Map;
      final publicRows =
          public == null ? null : (public['series'] as Map)['BTCUSDT'] as List;
      if (publicRows != null) {
        expect(public!['provider'], 'Binance Spot');
        expect(public['interval'], '5m');
        expect(publicRows, hasLength(80));
      }
      final date = publicRows == null
          ? List.generate(100, (i) => _begin + i * 60000)
          : [for (final row in publicRows) (row as List)[0] as int];
      final closeUtc = publicRows == null
          ? [for (final ms in date) ms + 60000]
          : [for (final row in publicRows) (row as List)[1] as int];
      final raw = publicRows == null
          ? List.generate(100, (i) {
              final close = 90 + i / 3 + i % 5;
              return TradeCandle(
                  close - (i.isEven ? 2 : -2), close + 4, close - 4, close,
                  sourceVolume: 1);
            })
          : [
              for (final row in publicRows)
                TradeCandle(
                    double.parse(row[2] as String),
                    double.parse(row[3] as String),
                    double.parse(row[4] as String),
                    double.parse(row[5] as String),
                    sourceVolume: double.parse(row[6] as String)),
            ];
      // Synthetic tests use a deliberately different visual series. It must
      // not set the base. Public evidence renders actual source candles.
      final display = publicRows != null
          ? raw
          : [
              for (final candle in raw)
                TradeCandle(candle.open + 8, candle.high + 8, candle.low + 8,
                    candle.close + 8,
                    sourceVolume: 1),
            ];
      late ChartPriceScale price;
      late ChartViewport viewport;
      late Size plot;
      late Rect rulerRect;
      Widget page({bool confirmed = true, String series = 'fixture'}) =>
          RepaintBoundary(
            key: const Key('pine-relative-capture'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(ar ? 'ar' : 'en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: fonts == null
                  ? null
                  : ThemeData(
                      fontFamily: 'NotoSans-Regular',
                      fontFamilyFallback: const ['NotoSansArabic-Regular'],
                    ),
              home: Scaffold(
                  body: PineViewportGesturePane(
                candles: raw,
                displayScaleCandles: display,
                revealedOpenUtcMs: date,
                revealedMarketCandles: [
                  for (final (i, row) in raw.indexed)
                    PineChartCandle(row, date[i], closeUtc[i],
                        confirmed: confirmed),
                ],
                seriesIdentity: series,
                drawingWitness: true,
                witnessStyle: PineViewportWitnessStyle(
                  editDrawings: true,
                  reserveCompactLegend: true,
                  calendarGrid: true,
                  chrome: PineViewportWitnessChrome(
                    title: publicRows != null
                        ? 'BINANCE:BTCUSDT · 5m'
                        : 'Synthetic chart',
                    volumeUnit: 'unit',
                    axisFontFamily:
                        fonts == null ? 'Liberation Sans' : 'NotoSans-Regular',
                  ),
                ),
                plot: (view, scale, size) {
                  price = scale;
                  viewport = view;
                  plot = size;
                  return CustomPaint(
                      painter: PineWorkspaceCandlePainter(
                    display,
                    view,
                    scale,
                    const Color(0xff089981),
                    const Color(0xfff23645),
                  ));
                },
              )),
            ),
          );

      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      final ruler = find.byKey(const ValueKey('pine-witness-rulers'));
      rulerRect = tester.getRect(ruler);
      Future<void> menu() async {
        await tester.tap(find.byTooltip(ar ? 'مقياس السعر' : 'Price scale'));
        await tester.pumpAndSettle();
      }

      Future<void> choose(String name) async {
        await menu();
        final action = find.byKey(ValueKey('pine-price-scale-$name'));
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      double firstVisibleRaw() {
        final (start, _) = viewport.visibleIndices(
            plotWidth: plot.width, candleCount: raw.length, overdraw: 0);
        return raw[start].close;
      }

      final rawY = price.y(raw.last.close);
      await choose('percent');
      expect(price.referenceMode, ChartPriceReferenceMode.percent);
      expect(price.referencePrice, firstVisibleRaw());
      expect(price.axisLabel(firstVisibleRaw(), 2), '0.00%');
      expect(price.y(raw.last.close), rawY);
      expect(price.price(rawY), closeTo(raw.last.close, 1e-8));
      final legend = tester
          .widget<CustomPaint>(find.byKey(
            const ValueKey('compact-chart-ohlc-legend'),
          ))
          .painter! as PineWitnessLegendPainter;
      expect(legend.candle.close, raw.last.close);
      expect(legend.scale.usesRelativeScale, isFalse);
      final ticks = PineWitnessCalendarGrid.price(price, plot.height);
      expect(ticks.length, greaterThan(2));
      expect(ticks.every((tick) => tick.y.isFinite), isTrue);
      await _capture(
          tester, 'relative-price-${ar ? 'ar' : 'en'}-percent-Linux');

      final oldBase = price.referencePrice;
      final plotGesture = rulerRect.topLeft + const Offset(145, 145);
      tester.binding.handlePointerEvent(PointerScrollEvent(
        position: plotGesture,
        scrollDelta: const Offset(-80, 0),
        kind: PointerDeviceKind.mouse,
      ));
      await tester.pumpAndSettle();
      expect(price.referencePrice, firstVisibleRaw());
      expect(price.referencePrice, isNot(oldBase));

      await choose('indexed100');
      expect(price.axisLabel(firstVisibleRaw(), 2), '100.00');
      await _capture(
          tester, 'relative-price-${ar ? 'ar' : 'en'}-indexed-Linux');
      final minimum = price.minimum;
      final priceRuler = rulerRect.topLeft + Offset(plot.width + 10, 145);
      tester.binding.handlePointerEvent(PointerScrollEvent(
        position: priceRuler,
        scrollDelta: const Offset(0, 34),
        kind: PointerDeviceKind.mouse,
      ));
      await tester.pumpAndSettle();
      expect(price.minimum, isNot(minimum));
      expect(price.referencePrice, firstVisibleRaw());
      final beforePlotDrag = price.minimum;
      final vertical = await tester.startGesture(plotGesture);
      await vertical.moveBy(const Offset(0, 24));
      await tester.pump();
      await vertical.moveBy(const Offset(0, 23));
      await tester.pump();
      await vertical.up();
      await tester.pumpAndSettle();
      expect(price.minimum, isNot(beforePlotDrag));
      expect(price.referencePrice, firstVisibleRaw());
      await choose('log');
      expect(price.usesLogarithmic, isTrue);
      expect(price.usesRelativeScale, isFalse);

      await tester.pumpWidget(page(confirmed: false, series: 'new fixture'));
      await tester.pumpAndSettle();
      expect(price.usesRelativeScale, isFalse);
      await menu();
      expect(
          find.byKey(const ValueKey('pine-price-scale-percent')), findsNothing);
      expect(find.byKey(const ValueKey('pine-price-scale-indexed100')),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
