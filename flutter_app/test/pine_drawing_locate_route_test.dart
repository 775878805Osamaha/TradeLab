import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_replay_playback.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace_chart.dart';

Finder key(String id) => find.byKey(Key(id));

void main() {
  final evidence = Platform.environment['TRADELAB_DRAWING_LOCATE_EVIDENCE'];
  if (evidence != null) {
    setUpAll(() async {
      for (final alias in ['NotoSans-Regular','NotoSansArabic-Regular','sans-serif']) {
        final name = alias == 'sans-serif' ? 'NotoSans-Regular' : alias;
        final data = File('/usr/share/fonts/truetype/noto/$name.ttf').readAsBytesSync();
        await (FontLoader(alias)..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets('offscreen drawing locates exact revealed UTC then retires stale scope ar=$ar', (t) async {
      t.view.physicalSize = const Size(320, 754);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final series = [
        for (var i = 0; i < 132; i++)
          PineChartCandle(TradeCandle(100.0+i%7,105.0+i%7,99.0+i%7,
            102.0+i%7-(i.isEven?0:3),sourceVolume:10.0+i%5),
            1764583200000+i*60000,1764583200000+(i+1)*60000)
      ];
      final cursor = ValueNotifier(130);
      addTearDown(cursor.dispose);
      const capture = Key('locate-drawing-evidence');
      await t.pumpWidget(RepaintBoundary(key: capture, child: MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: evidence == null ? null : preview34Theme(Brightness.light,
          fontFamily: 'NotoSans-Regular', fontFamilyFallback: const ['NotoSansArabic-Regular']),
        home: Scaffold(body: Column(children: [
          Text(ar ? 'شموع اختبار اصطناعية' : 'Synthetic test candles'),
          Expanded(child: ValueListenableBuilder<int>(
            valueListenable: cursor,
            builder: (context, count, child) => PineWorkspaceChart.replay(
              supplied: series,
              playback: PineReplayPlaybackFrame.fromReply(count, series.length, {
                'ok': true, 'cursor': count, 'length': series.length,
                'frame': <String,Object?>{'cursor': count, 'time_close': series[count-1].closeUtcMs},
                'drawings': <String,Object?>{},
              }),
              fullWitnessLabel: 'BINANCE:BTCUSDT · 1m',
              navigationWitness: true, drawingWitness: true, fillAvailableSpace: true,
            ),
          )),
        ])),
      )));
      await t.pumpAndSettle();
      Future<void> photo(String stage) async {
        if (evidence == null || !ar) return;
        final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(capture));
        await t.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$evidence/TradeLab-DrawingLocate-$stage-ar-Linux.png').writeAsBytesSync(
              png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }
      final plot = find.byWidgetPredicate((w) =>
        w is CustomPaint && w.painter is PineWorkspaceCandlePainter);
      final drawingLayer = find.byWidgetPredicate((w) =>
        w is CustomPaint && w.painter.runtimeType.toString() == '_TrendPainter');
      PineWorkspaceCandlePainter painter() =>
          t.widget<CustomPaint>(plot).painter! as PineWorkspaceCandlePainter;
      dynamic overlay() => t.widget<CustomPaint>(drawingLayer).painter;
      Future<void> tap(Finder finder) async {
        expect(finder, findsOneWidget);
        await t.ensureVisible(finder);
        await t.pumpAndSettle();
        await t.tap(finder);
        await t.pumpAndSettle();
      }
      Future<void> tools() =>
          tap(find.byTooltip(ar ? 'أدوات الرسم' : 'Drawing tools'));
      Future<void> manager() async {
        await tools();
        await tap(key('drawing-open-objects'));
      }

      await tools();
      await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
      final bounds = t.getRect(plot);
      for (final (x, y) in [(.34,.4),(.68,.64)]) {
        await t.tapAt(bounds.topLeft+Offset(bounds.width*x,bounds.height*y));
        await t.pump(const Duration(milliseconds: 20));
      }
      final drawing = (overlay().lines as List<PineWitnessTrend>).single;
      final index = series.indexWhere((c) => c.openUtcMs == drawing.first.openUtcMs);
      expect(index, greaterThan(100));
      final zoom = painter().viewport.barWidth;
      double x() => painter().viewport.chartX(
        index: index, plotWidth: t.getSize(plot).width, candleCount: cursor.value);
      Future<void> panAway() async {
        final box = t.getRect(plot);
        final finger = await t.startGesture(box.topLeft + Offset(box.width * .32, box.height * .22));
        for (var i=0; i<12; i++) {
          await finger.moveBy(const Offset(36,0));
          await t.pump(const Duration(milliseconds:65));
        }
        await finger.up();
        await t.pumpAndSettle();
        expect(x(), greaterThan(t.getSize(plot).width));
      }

      await panAway();
      await manager();
      final locate = key('drawing-object-locate-0');
      expect(locate, findsOneWidget, reason: 'An offscreen revealed drawing needs a functional way back.');
      await photo('object-menu');
      await tap(locate);
      expect(locate, findsNothing);
      expect(x(), closeTo(t.getSize(plot).width/2,1e-7));
      expect(painter().viewport.barWidth, zoom);
      expect((overlay().lines as List<PineWitnessTrend>).single, same(drawing));
      expect(overlay().selected, 0);
      expect(cursor.value, 130);
      await photo('located');

      await panAway();
      await manager();
      expect(locate, findsOneWidget);
      cursor.value = 95;
      await t.pumpAndSettle();
      expect(locate, findsNothing);
      cursor.value = 130;
      await t.pumpAndSettle();
      // Re-reveal cannot revive an old modal lease.
      expect(locate, findsNothing);
      expect(find.byTooltip(ar ? 'إغلاق' : 'Close'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
