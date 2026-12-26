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
  final evidence = Platform.environment['TRADELAB_DRAW_BATCH_EVIDENCE'];
  if (evidence != null) {
    setUpAll(() async {
      for (final alias in ['NotoSans-Regular','NotoSansArabic-Regular','sans-serif']) {
        final name = alias == 'sans-serif' ? 'NotoSans-Regular' : alias;
        final data = File('/usr/share/fonts/truetype/noto/$name.ttf').readAsBytesSync();
        await (FontLoader(alias)..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
      final icons = Platform.environment['EVIDENCE_ICONS'];
      if (icons != null) {
        final bytes = File(icons).readAsBytesSync();
        await (FontLoader('MaterialIcons')..addFont(
          Future.value(ByteData.sublistView(bytes)),
        )).load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets('bulk visibility of revealed drawing selection ar=$ar', (t) async {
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
      const capture = Key('batch-drawing-evidence');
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
            File('$evidence/TradeLab-DrawingBatch-$stage-ar-Linux.png').writeAsBytesSync(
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
      Future<void> rect(double x, double y, {bool ellipse = false}) async {
        await tools();
        await tap(find.text(ellipse
            ? (ar ? 'شكل بيضاوي' : 'Ellipse')
            : (ar ? 'مستطيل' : 'Rectangle')));
        final box = t.getRect(plot);
        for (final (dx, dy) in [(x, y), (x+.24,y+.17)]) {
          await t.tapAt(box.topLeft+Offset(box.width*dx,box.height*dy));
          await t.pump(const Duration(milliseconds:20));
        }
      }
      await rect(.25,.21, ellipse: true);
      await rect(.27,.71);
      List<PineWitnessTrend> lines() =>
          overlay().lines as List<PineWitnessTrend>;
      final originals = lines().toList();
      expect(originals, hasLength(3));
      final first = originals.first;
      final anchor = series.indexWhere((c) => c.openUtcMs == first.first.openUtcMs);
      expect(anchor, greaterThanOrEqualTo(0));
      expect(first.last.openUtcMs, greaterThan(first.first.openUtcMs));
      cursor.value = anchor + 1;
      await t.pumpAndSettle();
      await tools();
      expect(key('drawing-open-objects'), findsNothing);
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      cursor.value = 130;
      await t.pumpAndSettle();
      expect(lines().map((d) => (d.first, d.last)),
          originals.map((d) => (d.first, d.last)));
      final viewport = painter().viewport;
      await manager();
      final batch = key('drawing-object-open-batch');
      expect(batch, findsOneWidget, reason: 'Single visibility transaction for selected drawings.');
      await tap(batch);
      final search = key('drawing-batch-search');
      Future<void> searchFor(String value) async {
        await t.enterText(search, value);
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
      }
      await searchFor(ar ? 'مُسْتَطِيل' : 'ReCtAnGle');
      expect(key('drawing-batch-item-1'), findsNothing);
      await tap(key('drawing-batch-select-all'));
      expect(find.text(ar ? 'المحدد: 2' : 'Selected: 2'), findsOneWidget);
      await searchFor(ar ? 'بيضاوي' : 'ellipse');
      expect(key('drawing-batch-item-0'), findsNothing);
      expect(find.text(ar ? 'المطابق: 1 · محدد خارج البحث: 2'
          : 'Matches: 1 · selected outside filter: 2'), findsOneWidget);
      await photo('outside-filter');
      await searchFor(ar ? 'مستطيل' : 'rectangle');
      await photo('filtered-selection');
      final hide = key('drawing-batch-hide');
      final show = key('drawing-batch-show');
      expect(t.widget<PreviewAction>(show).onPressed,isNull);
      await tap(hide);
      expect(lines().map((d)=>d.hidden), [true,false,true]);
      expect(lines()[1],same(originals[1]));
      expect(lines().map((d)=>(d.first,d.last)), originals.map((d)=>(d.first,d.last)));
      await tap(batch);
      await tap(key('drawing-batch-item-2'));
      await tap(show);
      expect(lines().map((d)=>d.hidden), [true,false,false]);
      // The manager can be scrolled below its header at 320 dp. The system
      // back action must dismiss exactly the manager, not leave the chart.
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      expect(batch, findsNothing);
      expect(plot, findsOneWidget);
      await photo('chart');
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      await tap(undo);
      expect(lines().map((d)=>d.hidden), [true,false,true]);
      await tap(undo);
      for (var i=0;i<3;i++) {
        expect(lines()[i],same(originals[i]));
      }
      expect(painter().viewport,viewport);
      await manager();
      await tap(batch);
      await tap(key('drawing-batch-item-0'));
      await tap(key('drawing-batch-item-2'));
      cursor.value=95;
      await t.pumpAndSettle();
      cursor.value=130;
      await t.pumpAndSettle();
      await tap(hide);
      expect(lines().map((d)=>d.hidden), [false,false,false]);
      expect(cursor.value,130);
      expect(t.takeException(),isNull);
    });
  }
}
