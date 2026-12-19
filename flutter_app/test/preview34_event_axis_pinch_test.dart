import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_event_axis_pinch.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_kagi_panel.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_panel.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

void main() {
  for (final id in ['kagi', 'line-break']) {
    testWidgets('$id pinch zooms around focal slot, keeps native pan and close',
        (t) async {
      t.view.physicalSize = const Size(390, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final source = [
        for (var i = 0; i < 120; i++)
          PineChartCandle(
              TradeCandle(100.0 + i, 101.0 + i, 99.0 + i, 100.0 + i,
                  sourceVolume: 1),
              1700000100000 + i * 60000,
              1700000100000 + (i + 1) * 60000),
      ];
      // Kagi's rising/falling legs need confirmed reversals. Line Break can
      // use a one-directional fixture; both still bind to exact source UTC.
      final rows = id == 'kagi'
          ? [
              for (final (i, bar) in source.indexed)
                PineChartCandle(
                    TradeCandle(
                        i.isEven ? 100 : 106, 107, 99, i.isEven ? 100 : 106,
                        sourceVolume: 1),
                    bar.openUtcMs,
                    bar.closeUtcMs),
            ]
          : source;
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
        child: id == 'kagi'
            ? Preview34KagiPanel(
                symbol: 'BINANCE:BTCUSDT', source: rows, height: 260)
            : Preview34LineBreakPanel(symbol: 'BINANCE:BTCUSDT', source: rows),
      ))));
      await t.pumpAndSettle();
      Finder key(String suffix) => find.byKey(Key('preview34-$id-$suffix'));
      final scroll = key('event-scroll');
      final root = find.byType(Preview34EventAxisPinch);
      Preview34EventAxisPinch current() =>
          t.widget<Preview34EventAxisPinch>(root);
      final controller = current().controller;
      await t.drag(scroll, const Offset(115, 0));
      await t.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      await t.tapAt(t.getTopLeft(scroll) + const Offset(145, 80));
      await t.pumpAndSettle();
      final witnessFinder = key('source-time');
      final oldWitness = t.widget<Text>(witnessFinder).data;
      final oldZoom = current().zoom;
      controller.jumpTo(controller.position.maxScrollExtent / 2);
      await t.pumpAndSettle();
      double ordinalAt(double x) {
        final view = current();
        final viewport = controller.position.viewportDimension;
        final step =
            math.max(view.steps[view.zoom], viewport / view.eventCount);
        return (view.eventCount * step - viewport - controller.offset + x) /
            step;
      }

      final before = ordinalAt(145);
      final topLeft = t.getTopLeft(scroll);
      final a =
          await t.startGesture(topLeft + const Offset(101, 90), pointer: 41);
      final b =
          await t.startGesture(topLeft + const Offset(189, 90), pointer: 42);
      await t.pump();
      await a.moveTo(topLeft + const Offset(72, 90));
      await b.moveTo(topLeft + const Offset(218, 90));
      await t.pump();
      await a.moveTo(topLeft + const Offset(52, 90));
      await b.moveTo(topLeft + const Offset(238, 90));
      await t.pumpAndSettle();
      await a.up();
      await b.up();
      await t.pumpAndSettle();
      expect(current().zoom, greaterThan(oldZoom));
      expect(ordinalAt(145), closeTo(before, .35));
      expect(t.widget<Text>(witnessFinder).data, oldWitness);
      final at = controller.offset;
      await t.drag(scroll, const Offset(-96, 0));
      await t.pumpAndSettle();
      expect(controller.offset, lessThan(at));
      expect(t.widget<Text>(witnessFinder).data, oldWitness);
      await t.tap(key('zoom--1'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(witnessFinder).data, oldWitness);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('rewinding a revealed source retires the held pinch', (t) async {
    final rows = [
      for (var i = 0; i < 100; i++)
        PineChartCandle(
            TradeCandle(100.0 + i, 101.0 + i, 99.0 + i, 100.0 + i,
                sourceVolume: 1),
            1700000100000 + i * 60000,
            1700000100000 + (i + 1) * 60000)
    ];
    final limit = ValueNotifier(rows.length);
    addTearDown(limit.dispose);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: ValueListenableBuilder<int>(
        valueListenable: limit,
        builder: (_, count, child) => Preview34LineBreakPanel(
            symbol: 'BINANCE:BTCUSDT',
            source: rows,
            revealedSourceCount: count),
      ),
    ))));
    await t.pumpAndSettle();
    final scroll = find.byKey(const Key('preview34-line-break-event-scroll'));
    final anchor = t.getTopLeft(scroll);
    final root = find.byType(Preview34EventAxisPinch);
    final zoom = t.widget<Preview34EventAxisPinch>(root).zoom;
    final a = await t.startGesture(anchor + const Offset(110, 80), pointer: 70);
    final b = await t.startGesture(anchor + const Offset(170, 80), pointer: 71);
    await t.pump();
    limit.value = 56;
    await t.pumpAndSettle();
    await a.moveTo(anchor + const Offset(30, 80));
    await b.moveTo(anchor + const Offset(250, 80));
    await t.pumpAndSettle();
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(t.widget<Preview34EventAxisPinch>(root).zoom, zoom);
    final utc = t
        .widget<Text>(find.byKey(const Key('preview34-line-break-source-time')))
        .data!;
    expect(DateTime.parse(utc).millisecondsSinceEpoch, rows[55].closeUtcMs);
    expect(t.takeException(), isNull);
  });
}
