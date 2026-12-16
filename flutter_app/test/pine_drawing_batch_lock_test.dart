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
  final evidence = Platform.environment['TRADELAB_DRAW_LOCK_EVIDENCE'];
  if (evidence != null) {
    setUpAll(() async {
      for (final alias in ['NotoSans-Regular','NotoSansArabic-Regular','sans-serif']) {
        final name = alias == 'sans-serif' ? 'NotoSans-Regular' : alias;
        final data = File('/usr/share/fonts/truetype/noto/$name.ttf').readAsBytesSync();
        await (FontLoader(alias)..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
      final fontDir = Platform.environment['FLUTTER_ROOT'];
      if (fontDir != null) {
        final icons = File('$fontDir/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
        final bytes = icons.readAsBytesSync();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    });
  }
  for (final ar in [false, true]) {
    testWidgets('bulk lock, copy and deletion preserve drawing identity ar=$ar', (t) async {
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
            File('$evidence/TradeLab-DrawingLockBatch-$stage-ar-Linux.png').writeAsBytesSync(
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
      Future<void> rect(double x, double y) async {
        await tools();
        await tap(find.text(ar ? 'مستطيل' : 'Rectangle'));
        final box = t.getRect(plot);
        for (final (dx, dy) in [(x, y), (x+.24,y+.17)]) {
          await t.tapAt(box.topLeft+Offset(box.width*dx,box.height*dy));
          await t.pump(const Duration(milliseconds:20));
        }
      }
      await rect(.25,.21);
      await rect(.27,.71);
      List<PineWitnessTrend> lines() =>
          overlay().lines as List<PineWitnessTrend>;
      await manager();
      await tap(key('drawing-object-visibility-2'));
      final originals = lines().toList();
      expect(originals, hasLength(3));
      expect(originals.map((d) => d.hidden), [false,false,true]);
      final viewport = painter().viewport;
      final batch = key('drawing-object-open-batch');
      await tap(batch);
      final mode = key('drawing-batch-mode-position');
      expect(mode, findsOneWidget, reason: 'Position lock must be independent from visibility.');
      await tap(mode);
      final all = key('drawing-batch-select-all');
      final clear = key('drawing-batch-clear');
      final lock = key('drawing-batch-lock');
      final unlock = key('drawing-batch-unlock');
      expect(t.widget<PreviewAction>(lock).onPressed, isNull);
      await tap(all);
      expect(t.widget<PreviewAction>(all).onPressed, isNull);
      await tap(clear);
      expect(t.widget<PreviewAction>(lock).onPressed, isNull);
      expect(t.widget<PreviewAction>(clear).onPressed, isNull);
      await tap(key('drawing-batch-item-0'));
      await tap(key('drawing-batch-item-2'));
      await photo('select');
      expect(t.widget<PreviewAction>(unlock).onPressed, isNull);
      await tap(lock);
      expect(lines().map((d)=>d.positionLocked), [true,false,true]);
      expect(lines().map((d)=>d.hidden), [false,false,true]);
      expect(lines()[1],same(originals[1]));
      expect(lines().map((d)=>(d.first,d.last)), originals.map((d)=>(d.first,d.last)));

      await tap(batch);
      await tap(mode);
      await tap(key('drawing-batch-item-2'));
      expect(t.widget<PreviewAction>(lock).onPressed,isNull);
      await tap(unlock);
      expect(lines().map((d)=>d.positionLocked), [true,false,false]);
      expect(lines()[2].hidden,isTrue);
      await tap(key('drawing-object-select-0'));
      await tap(find.byTooltip(ar ? 'تنسيق الرسم' : 'Drawing style'));
      expect(t.widget<PreviewRow>(key('drawing-exact-coordinates')).onTap,isNull);
      await tap(find.byTooltip(ar ? 'إغلاق' : 'Close'));
      final undo = find.byTooltip(ar ? 'تراجع عن الرسم' : 'Undo last drawing');
      await tap(undo);
      expect(lines().map((d)=>d.positionLocked), [true,false,true]);
      await tap(undo);
      for (var i=0;i<3;i++) {
        expect(lines()[i],same(originals[i]));
      }
      expect(painter().viewport,viewport);

      await manager();
      await tap(batch);
      await tap(mode);
      await tap(all);
      cursor.value=95;
      await t.pumpAndSettle();
      cursor.value=130;
      await t.pumpAndSettle();
      await tap(lock);
      expect(lines().map((d)=>d.positionLocked), [false,false,false]);
      expect(lines().map((d)=>d.hidden), [false,false,true]);
      expect(cursor.value,130);

      final duplicate = key('drawing-batch-duplicate');
      await tap(batch);
      expect(t.widget<PreviewAction>(duplicate).onPressed, isNull);
      await tap(key('drawing-batch-item-2'));
      await tap(key('drawing-batch-item-0'));
      await photo('copy');
      await tap(duplicate);
      expect(lines(), hasLength(5));
      final copies = lines().skip(3).toList();
      for (final (copy, original) in [(copies[0], originals[0]),
          (copies[1], originals[2])]) {
        expect(identical(copy, original), isFalse);
        expect((copy.first, copy.last, copy.hidden, copy.positionLocked),
            (original.first, original.last, original.hidden, original.positionLocked));
      }
      expect(lines().take(3), orderedEquals(originals));
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      await tap(undo);
      expect(lines(), orderedEquals(originals));
      await tap(find.byTooltip(ar ? 'إعادة تغيير الرسم' : 'Redo drawing change'));
      expect(lines(), orderedEquals([...originals, ...copies]));
      await tap(undo);
      expect(lines(), orderedEquals(originals));

      await manager();
      await tap(batch);
      await tap(all);
      cursor.value=95;
      await t.pumpAndSettle();
      cursor.value=130;
      await t.pumpAndSettle();
      await tap(duplicate);
      expect(lines(), orderedEquals(originals), reason: 'Stale selection cannot add copies.');
      expect(painter().viewport,viewport);

      final delete = key('drawing-batch-delete');
      final confirmDelete = key('drawing-batch-confirm-delete');
      await tap(key('drawing-object-select-1'));
      expect(overlay().selected, 1);
      await manager();
      await tap(batch);
      expect(t.widget<PreviewAction>(delete).onPressed, isNull);
      await tap(key('drawing-batch-item-2'));
      await tap(key('drawing-batch-item-0'));
      await tap(delete);
      expect(lines(), orderedEquals(originals));
      await tap(key('drawing-batch-cancel-delete'));
      expect(lines(), orderedEquals(originals));
      expect(t.widget<PreviewAction>(delete).onPressed, isNotNull);
      await tap(delete);
      await photo('delete');
      await tap(confirmDelete);
      expect(lines(), orderedEquals([originals[1]]));
      expect(overlay().selected, 0);
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      await photo('after-delete');
      await tap(undo);
      expect(lines(), orderedEquals(originals));
      await tap(find.byTooltip(ar ? 'إعادة تغيير الرسم' : 'Redo drawing change'));
      expect(lines(), orderedEquals([originals[1]]));
      await tap(undo);
      await manager();
      await tap(batch);
      await tap(all);
      await tap(delete);
      cursor.value=95;
      await t.pumpAndSettle();
      cursor.value=130;
      await t.pumpAndSettle();
      await tap(confirmDelete);
      expect(lines(), orderedEquals(originals), reason: 'Stale confirmation cannot delete.');
      expect(painter().viewport,viewport);

      final toFront = key('drawing-batch-to-front');
      final toBack = key('drawing-batch-to-back');
      await tap(key('drawing-object-select-1'));
      await manager();
      await tap(batch);
      expect(t.widget<PreviewAction>(toFront).onPressed, isNull);
      await tap(all);
      expect(t.widget<PreviewAction>(toFront).onPressed, isNull);
      expect(t.widget<PreviewAction>(toBack).onPressed, isNull);
      await tap(clear);
      await tap(key('drawing-batch-item-2'));
      await tap(key('drawing-batch-item-0'));
      await photo('stack');
      await tap(toFront);
      final front = [originals[1], originals[0], originals[2]];
      expect(lines(), orderedEquals(front));
      expect(overlay().selected, 0);
      await tap(batch);
      await tap(key('drawing-batch-item-1'));
      await tap(key('drawing-batch-item-2'));
      expect(t.widget<PreviewAction>(toFront).onPressed, isNull);
      await tap(toBack);
      final back = [originals[0], originals[2], originals[1]];
      expect(lines(), orderedEquals(back));
      expect(overlay().selected, 2);
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      await tap(undo);
      expect(lines(), orderedEquals(front));
      await tap(find.byTooltip(ar ? 'إعادة تغيير الرسم' : 'Redo drawing change'));
      expect(lines(), orderedEquals(back));
      await tap(undo);
      await tap(undo);
      expect(lines(), orderedEquals(originals));
      await manager();
      await tap(batch);
      await tap(key('drawing-batch-item-0'));
      cursor.value=95;
      await t.pumpAndSettle();
      cursor.value=130;
      await t.pumpAndSettle();
      await tap(toFront);
      expect(lines(), orderedEquals(originals));
      expect(painter().viewport,viewport);

      // Reorder revealed objects in slots 1 and 2 without displacing
      // original slot 0, whose right anchor has not been revealed.
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      final shortAnchors = [
        for (final d in originals.skip(1)) ...[d.first.openUtcMs, d.last.openUtcMs],
      ];
      final lastShort = shortAnchors.reduce((a, b) => a > b ? a : b);
      final partial = series.indexWhere((bar) => bar.openUtcMs == lastShort) + 1;
      expect(partial, greaterThan(0));
      expect(originals[0].last.openUtcMs, greaterThan(lastShort));
      cursor.value = partial;
      await t.pumpAndSettle();
      await manager();
      await tap(batch);
      expect(key('drawing-batch-item-2'), findsNothing);
      await tap(key('drawing-batch-item-0'));
      await tap(toFront);
      cursor.value = 130;
      await t.pumpAndSettle();
      expect(lines(), orderedEquals([originals[0], originals[2], originals[1]]));
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      await tap(undo);
      expect(lines(), orderedEquals(originals));
      await manager();

      if (!ar) {
        for (final size in [6, 12, 24, 48]) {
          await tap(batch);
          await tap(all);
          await tap(duplicate);
          expect(lines(), hasLength(size));
        }
        await tap(batch);
        await tap(all);
        expect(t.widget<PreviewAction>(duplicate).onPressed,isNull);
        expect(key('drawing-batch-copy-capacity'), findsOneWidget);
        expect(lines(), hasLength(48));
        await tap(clear);
        for (var i = 0; i < 16; i++) {
          await tap(key('drawing-batch-item-$i'));
        }
        await tap(duplicate);
        expect(lines(), hasLength(64));
        await tap(batch);
        await tap(key('drawing-batch-item-0'));
        expect(t.widget<PreviewAction>(duplicate).onPressed,isNull);
        expect(lines(), hasLength(64));
      }
      expect(cursor.value,130);
      expect(t.takeException(),isNull);
    });
  }
}
