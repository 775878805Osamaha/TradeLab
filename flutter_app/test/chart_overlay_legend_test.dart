import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/chart/chart_indicator_preferences.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/chart/chart_candle_readout.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/market_controller.dart';
import 'package:tradelab_flutter/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/chart/chart_overlay_appearance.dart';
import 'package:tradelab_flutter/chart/chart_overlay_legend.dart';
import 'package:tradelab_flutter/chart/chart_study_appearance.dart';

void main(){
  test('panned OHLC never describes the offscreen latest candle', () {
    const viewport = ChartViewport(barWidth: 10, scrollBars: 20, rightMarginBars: 0);
    final bars = List.generate(100, (i) => TradeCandle(
      i + 100.0, i + 105.0, i + 95.0, i + 101.0,
    ));
    final readout = ChartCandleReadout.resolve(bars, viewport, 100)!;
    expect(readout.index, 79);
    expect(readout.candle.close, 180);
    expect(readout.change, 1);
    expect(ChartCandleReadout.resolve(bars, viewport.jumpToLatest(), 100)?.index, 99);
    expect(ChartCandleReadout.resolve(bars, viewport, 100, touchX: 15)?.index, 71);
    expect(ChartCandleReadout.resolve(bars, viewport, 0), isNull);
  });

  test('legend uses only revealed selected values and respects hidden plots',(){
    final series=<ChartOverlaySeries>[
      (plot:ChartOverlayPlot.sma,label:'SMA 12',values:[null,100,101,102]),
      (plot:ChartOverlayPlot.ema,label:'EMA 14',values:[99,100,double.nan,103]),
    ];
    final style=ChartOverlayAppearance.standard.withPlot(ChartOverlayPlot.sma,
      const StudyPlotStyle(visible:false));
    expect(overlayLegendEntries(series,style,index:1,revealedCount:2).single.value,100);
    expect(overlayLegendEntries(series,style,index:3,revealedCount:2).single.value,isNull);
    expect(overlayLegendEntries(series,style,index:null,revealedCount:4).single.value,isNull);
    expect(overlayLegendEntries(series,style,index:2,revealedCount:4).single.value,isNull);
    expect(overlayLegendEntries(series,ChartOverlayAppearance.standard,index:0,revealedCount:4).first.value,isNull);
  });
  testWidgets('legend stays compact at 320px and opens appearance settings',(tester)async{
    await tester.binding.setSurfaceSize(const Size(320,600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    var opened=false;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Align(alignment:Alignment.topCenter,
      child:ChartOverlayLegend(entries:[
        for(final plot in ChartOverlayPlot.values)
          (plot:plot,label:plot.label,value:plot==ChartOverlayPlot.ema?null:35000.25,color:plot.nativeColor),
      ],background:Colors.white,foreground:Colors.black,format:(v)=>v.toStringAsFixed(2),
        onSettings:()=>opened=true)))));
    expect(find.text('EMA  —'),findsOneWidget);
    expect(find.text('SMA  35000.25'),findsOneWidget);
    final settings = find.byKey(const Key('chart-overlay-legend-settings'));
    expect(tester.getSize(find.byType(ChartOverlayLegend)).height, lessThanOrEqualTo(44));
    expect(tester.getSize(settings), const Size(44, 44));
    await tester.drag(find.byKey(const Key('chart-overlay-legend-scroll')),const Offset(-500,0));
    await tester.pumpAndSettle();
    await tester.tap(settings);
    expect(opened,isTrue);expect(tester.takeException(),isNull);
  });
  testWidgets('price legend follows the inspected candle and actual chart precision',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'tradelab-chart-indicator-settings-v1':
          ChartIndicatorPreferences(sma: true).encode(),
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = MarketController(api: MarketApi(client: MockClient((request) async {
      if (request.url.path != '/api/v3/klines') {
        return http.Response('{"error":"offline fixture"}', 503);
      }
      return http.Response(jsonEncode(List.generate(90, (i) {
        final time = 1700000000000 + i * 3600000;
        String quote(int offset) => ((400 + i + offset) / 1000000).toStringAsFixed(6);
        return [time, quote(0), quote(4), quote(-4), quote(1), '1', time + 3599999];
      })), 200);
    })));
    addTearDown(controller.dispose);
    await tester.pumpWidget(TradeLabApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('symbol-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chart-symbol-search')), 'BTC');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chart-symbol-option-BTCUSDT')));
    await tester.pumpAndSettle();

    final legendFinder = find.byType(ChartOverlayLegend);
    ChartOverlayLegend legend() => tester.widget<ChartOverlayLegend>(legendFinder);
    final latest = legend().entries.single.value!;
    expect(latest, closeTo(.0004845, 1e-12));
    expect(legend().format(latest), isNot('0.00'));

    final chart = find.byKey(const Key('chart-gesture-area'));
    final dynamic painter = tester.widget<CustomPaint>(find.descendant(
        of: chart, matching: find.byType(CustomPaint)).first).painter;
    final viewport = painter.viewport as ChartViewport;
    final bounds = tester.getRect(chart);
    final width = bounds.width - 61;
    const index = 75;
    final x = viewport.chartX(index: index, candleCount: 90, plotWidth: width);
    await tester.longPressAt(bounds.topLeft + Offset(x, bounds.height / 2));
    await tester.pumpAndSettle();
    final inspected = legend().entries.single.value!;
    expect(inspected, closeTo(.0004705, 1e-12));
    expect(legend().format(inspected), isNot(legend().format(latest)));
    await tester.binding.setSurfaceSize(const Size(470, 844));
    await tester.pumpAndSettle();
    expect(legend().entries.single.value, closeTo(inspected, 1e-12));
    final readout = find.descendant(
      of: find.byKey(const Key('chart-ohlc-readout')), matching: find.byType(Text));
    final text = tester.widget<Text>(readout).data!;
    final close = RegExp(r'C ([0-9.]+)').firstMatch(text)!.group(1)!;
    expect(legend().format(inspected).split('.').last.length,
        close.split('.').last.length);

    final resized = tester.getRect(chart);
    final blankX = resized.width - 61 - 3;
    await tester.longPressAt(resized.topLeft + Offset(blankX, resized.height / 2));
    await tester.pumpAndSettle();
    expect(legend().entries.single.value, isNull);
    expect(find.byKey(const Key('chart-ohlc-readout')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
