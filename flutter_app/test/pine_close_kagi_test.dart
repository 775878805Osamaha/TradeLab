import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_close_kagi.dart';

PineChartCandle bar(int n, double close, {bool confirmed = true}) =>
    PineChartCandle(TradeCandle(close, close + 1, close - 1, close),
        1700000100000 + n * 60000, 1700000100000 + (n + 1) * 60000,
        confirmed: confirmed);

void main() {
  test('fixed reversal oracle: seed, extensions, exact threshold and gaps', () {
    final rows = [
      for (final (i, close)
          in [100, 101, 103, 105, 103, 102, 99, 99, 102, 104].indexed)
        bar(i, close.toDouble()),
      bar(12, 150),
      bar(13, 151),
      bar(14, 147),
      bar(15, 152),
      bar(17, 25),
      bar(18, 28),
      bar(19, 900, confirmed: false),
    ];
    final full = PineCloseKagi.fromRevealed(rows, rows.length, reversal: 3);
    final marks = full.tape.events
        .map((e) => (e.sourceOrdinal, e.origin, e.tip, e.leg, e.segment));
    expect(marks, [
      (2, 100.0, 103.0, 0, 0),
      (3, 100.0, 105.0, 0, 0),
      (5, 105.0, 102.0, 1, 0),
      (6, 105.0, 99.0, 1, 0),
      (8, 99.0, 102.0, 2, 0),
      (9, 99.0, 104.0, 2, 0),
      (12, 150.0, 147.0, 3, 1),
      (13, 147.0, 152.0, 4, 1),
      (15, 25.0, 28.0, 5, 2),
    ]);
    expect(full.gaps, 2);
    for (var end = 0; end <= rows.length; end++) {
      final partial = PineCloseKagi.fromRevealed(rows, end, reversal: 3);
      expect(partial.tape.events,
          full.tape.events.where((e) => e.sourceOrdinal < end));
    }
    final address = full.tape.addressAt(6, revealedSourceCount: rows.length)!;
    expect(full.tape.resolve(address, revealedSourceCount: 12), isNull);
    expect(full.tape.resolve(address, revealedSourceCount: 13)?.market,
        same(rows[12]));
  });

  test('independent extrema oracle over 1400 close samples and 4 thresholds',
      () {
    final rng = Random(904);
    final closes = <int>[300];
    for (var i = 1; i < 1400; i++) {
      closes.add(closes.last + rng.nextInt(15) - 7);
    }
    final rows = [
      for (final (i, value) in closes.indexed) bar(i, value.toDouble())
    ];
    for (final amount in [1, 3, 9, 24]) {
      // Batch oracle: find first threshold breach; then search for the next
      // close that reverses the running extrema. Collect record highs/lows
      // strictly inside those segments, not per-row updates of the projector.
      final expected = <(int, double, double, int)>[];
      var first = closes.indexWhere((v) => (v - closes.first).abs() >= amount);
      var origin = closes.first;
      var leg = 0;
      while (first >= 0) {
        final up = closes[first] > origin;
        var reversal = -1;
        var extreme = origin;
        for (var i = first; i < closes.length; i++) {
          final close = closes[i];
          if (up ? close > extreme : close < extreme) {
            extreme = close;
            expected.add((i, origin.toDouble(), extreme.toDouble(), leg));
          } else if ((extreme - close).abs() >= amount) {
            reversal = i;
            break;
          }
        }
        origin = extreme;
        first = reversal;
        leg++;
      }
      final actual = PineCloseKagi.fromRevealed(rows, rows.length,
              reversal: amount.toDouble())
          .tape
          .events;
      expect(actual.map((e) => (e.sourceOrdinal, e.origin, e.tip, e.leg)),
          expected);
    }
  });

  test('fractional threshold is exact; rejects rounded and overlapping inputs',
      () {
    final rows = [bar(0, .21), bar(1, .31), bar(2, .22), bar(3, .21)];
    expect(
        PineCloseKagi.fromRevealed(rows, 4, reversal: .1)
            .tape
            .events
            .map((e) => e.sourceOrdinal),
        [1, 3]);
    expect(() => PineCloseKagi.fromRevealed(rows, 4, reversal: .000000001),
        throwsFormatException);
    expect(
        () => PineCloseKagi.fromRevealed([rows.first, rows.first], 2,
            reversal: .1),
        throwsFormatException);
  });

  testWidgets(
      'chart type opens Kagi, real settings change paths, source crosshair and exit',
      (t) async {
    const root = Key('kagi-evidence');
    final evidence = Platform.environment['TRADELAB_KAGI_EVIDENCE'];
    t.view.physicalSize = const Size(360, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      for (final family in ['KagiEvidence', 'sans-serif']) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(raw))))
            .load();
      }
    }
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final source = [
      for (final (i, p) in [
        100,
        101,
        105,
        110,
        108,
        101,
        99,
        106,
        111,
        108,
        101,
        105,
        114,
        104,
        100
      ].indexed)
        bar(i + (i >= 9 ? 3 : 0), p.toDouble()),
    ];
    await t.pumpWidget(RepaintBoundary(
        key: root,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme:
              ThemeData(fontFamily: evidence == null ? null : 'KagiEvidence'),
          home: Scaffold(
              body: Preview34ChartScreen(
            active: true,
            symbols: symbols,
            onImmersive: (_) {},
            onAccount: () {},
            loadMarket: (symbol, interval) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                source,
                const [],
                null),
            loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
                'Test fixture',
                'BINANCE:${symbol.code}',
                interval,
                [],
                const [],
                null),
          )),
        )));
    await t.pumpAndSettle();
    final regular = find.byKey(const Key('preview34-canvas-area'));
    final element = t.element(regular);
    await t.tap(find.byKey(const Key('preview34-chart-more')));
    await t.pumpAndSettle();
    final type = find.byKey(const Key('preview34-chart-type-row'));
    await t.ensureVisible(type);
    await t.tap(type);
    await t.pumpAndSettle();
    final tile = find.byKey(const Key('preview34-type-kagi'));
    await t.ensureVisible(tile);
    await t.tap(tile);
    await t.pumpAndSettle();
    expect(regular, findsNothing);
    final plot = find.byKey(const Key('preview34-kagi-plot'));
    expect(plot, findsOneWidget);
    final summary = find.byKey(const Key('preview34-kagi-leg-count'));
    final before = t.widget<Text>(summary).data;
    final input = find.byKey(const Key('preview34-kagi-reversal'));
    final apply = find.byKey(const Key('preview34-kagi-apply'));
    await t.enterText(input, '0');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, before);
    expect(find.byKey(const Key('preview34-kagi-invalid')), findsOneWidget);
    await t.enterText(input, '٤٫٠');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(t.widget<Text>(summary).data, isNot(before));
    expect(t.widget<Text>(summary).data, contains('Reversal 4.0'));
    expect(t.widget<TextField>(input).controller!.text, '4.0',
        reason:
            'The applied value remains readable after accepting localized input.');
    final market = find.byKey(const Key('preview34-kagi-market'));
    await t.tapAt(t.getTopLeft(plot) + const Offset(10, 80));
    await t.pumpAndSettle();
    expect(t.widget<Text>(market).data, contains('110.0'));
    final older = find.byKey(const Key('preview34-kagi-inspect--1'));
    final newer = find.byKey(const Key('preview34-kagi-inspect-1'));
    final position =
        find.byKey(const Key('preview34-kagi-inspection-position'));
    final sourceTime = find.byKey(const Key('preview34-kagi-source-time'));
    final tipUtc = t.widget<Text>(sourceTime).data;
    final positionBefore = t.widget<Text>(position).data;
    await t.ensureVisible(older);
    await t.tap(older);
    await t.pumpAndSettle();
    expect(positionBefore, 'Point 2 of 2');
    expect(t.widget<Text>(position).data, 'Point 1 of 2');
    expect(t.widget<Text>(market).data, 'Original market close: 105.0');
    final inspectedUtc = t.widget<Text>(sourceTime).data;
    expect(inspectedUtc, isNot(tipUtc));
    expect(
        inspectedUtc,
        DateTime.fromMillisecondsSinceEpoch(source[2].closeUtcMs, isUtc: true)
            .toIso8601String());
    await t.tap(newer);
    await t.pumpAndSettle();
    expect(t.widget<Text>(sourceTime).data, tipUtc);
    await t.tap(older);
    await t.pumpAndSettle();
    Future<void> applyReversal(String amount) async {
      await t.ensureVisible(input);
      await t.enterText(input, amount);
      await t.tap(apply);
      await t.pumpAndSettle();
    }

    await applyReversal('7');
    expect(plot, findsOneWidget);
    expect(market, findsNothing);
    expect(find.byKey(const Key('preview34-kagi-inspection-unavailable')),
        findsOneWidget);
    await applyReversal('4');
    expect(t.widget<Text>(market).data, 'Original market close: 105.0');
    expect(t.widget<Text>(sourceTime).data, inspectedUtc);
    if (evidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(evidence).writeAsBytesSync(bytes!);
    }
    await t.tap(find.byKey(const Key('preview34-kagi-exit')));
    await t.pumpAndSettle();
    expect(t.element(regular), same(element));
    expect(plot, findsNothing);
    expect(t.takeException(), isNull);
  });
}
