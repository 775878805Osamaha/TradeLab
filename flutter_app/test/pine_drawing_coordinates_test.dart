import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tradelab_flutter/chart/chart_annotations.dart';
import 'package:tradelab_flutter/chart/chart_drawing_coordinates.dart';
import 'package:tradelab_flutter/chart/chart_coordinate_input.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/pine_runtime/pine_raw_drawing_magnet.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/chart/chart_viewport.dart';
import 'package:tradelab_flutter/pine_runtime/pine_viewport_gesture_pane.dart';

void main() {
  test('coordinate inputs preserve localized prices and revealed bounds', () {
    for (final input in [' 12 ', '١٢', '۱۲']) {
      expect(parseChartCandleOrdinal(input, 12), 12);
      expect(parseChartCandleOrdinal(input, 11), isNull);
    }
    for (final input in ['0', '١٫٢', '۱۲٬۰۰۰', '-5', '1e2']) {
      expect(parseChartCandleOrdinal(input, 100), isNull);
    }
    for (final input in ['120.05', '١٢٠٫٠٥', '۱۲۰٫۰۵']) {
      expect(parseChartCoordinatePrice(input), 120.05);
    }
    for (final input in ['١٬٢٠٠', '1,200', '١٢٫٫٠٥', '0', 'NaN', '1e999']) {
      expect(parseChartCoordinatePrice(input), isNull);
    }
  });

  for (final ar in [false, true]) {
    testWidgets('ordinal coordinate dialog applies or cancels atomically (ar=$ar)',
        (tester) async {
      const original = ChartPattern(
        tool: ChartDrawingTool.trendLine,
        start: ChartAnchor(0, 100),
        end: ChartAnchor(4, 125),
        strokeWidth: 2,
      );
      ChartPattern? picked;
      await tester.pumpWidget(MaterialApp(
        locale: Locale(ar ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () async {
            picked = await showDialog<ChartPattern>(
              context: context,
              builder: (_) => const ChartDrawingCoordinates(
                pattern: original, revealedCount: 8,
              ),
            );
          },
          child: const Text('Edit'),
        ))),
      ));
      final index = find.byKey(const Key('drawing-coordinate-index-0'));
      final price = find.byKey(const Key('drawing-coordinate-price-0'));
      final apply = find.byKey(const Key('drawing-coordinate-apply'));
      Future<void> enter(Finder field, String text) async {
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await enter(index, ar ? '٩' : '9');
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      await enter(index, ar ? '٨' : '8');
      await enter(price, ar ? '١٬٢٠٠' : '1,200');
      expect(tester.widget<FilledButton>(apply).onPressed, isNull);
      await enter(price, ar ? '۱۲۰٫۰۵' : '120.05');
      expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
      expect(picked, isNull);
      await tester.tap(find.text(ar ? 'إلغاء' : 'Cancel'));
      await tester.pumpAndSettle();
      expect(picked, isNull);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await enter(index, ar ? '٨' : '8');
      await enter(price, ar ? '۱۲۰٫۰۵' : '120.05');
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(picked!.start.index, 7);
      expect(picked!.start.price, 120.05);
      expect(picked!.end, same(original.end));
      expect(picked!.strokeWidth, 2);
      expect(original.start.index, 0);
      expect(tester.takeException(), isNull);
    });
  }

  test('magnet only uses the selected raw confirmed candle close', () {
    const raw = TradeCandle(110, 125, 100, 115);
    const other = TradeCandle(110, 125, 100, 114);
    const confirmed = PineChartCandle(raw, 1000, 2000);
    const unfinished = PineChartCandle(raw, 1000, 2000, confirmed: false);
    const free = (openUtcMs: 1000, price: 114.75);
    for (final scale in const [ChartPriceScale(80, 140, 500),
      ChartPriceScale(80, 140, 500, logarithmic: true, inverted: true)]) {
      final y = scale.y(raw.close) + 1;
      expect(pineRawDrawingMagnet(free, pointerY: y, scale: scale,
          candle: confirmed, market: raw), (openUtcMs: 1000, price: 115.0));
      expect(pineRawDrawingMagnet(free, pointerY: y, scale: scale,
          candle: unfinished, market: raw), free);
      expect(pineRawDrawingMagnet(free, pointerY: y, scale: scale,
          candle: confirmed, market: other), free);
      expect(pineRawDrawingMagnet(free, pointerY: scale.y(133), scale: scale,
          candle: confirmed, market: raw), free);
    }
  });

  final starts = [
    DateTime.utc(2025, 2, 28, 10, 2, 0, 15).millisecondsSinceEpoch,
    DateTime.utc(2025, 2, 28, 10, 17).millisecondsSinceEpoch,
    DateTime.utc(2025, 2, 28, 11).millisecondsSinceEpoch,
  ];
  test(
      'exact UTC, millisecond and Arabic price input resolves only revealed opens',
      () {
    expect(PineDrawingMarketCoordinates.utcLabel(starts.first),
        '2025-02-28 10:02:00.015');
    expect(
        PineDrawingMarketCoordinates.parse(
            '٢٠٢٥-٠٢-٢٨ ١٠:٠٢:٠٠.٠١٥', '١٢٣٫٤٥٦٧٨٩', starts),
        (openUtcMs: starts.first, price: 123.456789));
    expect(
        PineDrawingMarketCoordinates.candleIndex(
            '2025-02-28T10:17:00Z', starts),
        1);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-28 10:07:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-29 10:17:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex('2025-02-28 10:16:60', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.candleIndex(
            '2025-02-28T10:17:00+03:00', starts),
        isNull);
    expect(
        PineDrawingMarketCoordinates.parse(
            '2025-02-28 10:17:00', 'Infinity', starts),
        isNull);
  });

  test(
      'scope revalidation preserves shape constraints and rejects unrevealed anchors',
      () {
    final a = (openUtcMs: starts[0], price: 105.125);
    final b = (openUtcMs: starts[2], price: 111.875);
    final pair = (first: a, last: b);
    bool valid(PineWitnessDrawingKind kind, PineMarketCoordinatePair coords,
            List<int> visible, {bool logarithmic = false}) =>
        PineDrawingMarketCoordinates.valid(kind, coords, visible,
            logarithmic: logarithmic);
    expect(valid(PineWitnessDrawingKind.trend, pair, starts), isTrue);
    expect(
        valid(PineWitnessDrawingKind.timeRange, pair, starts.take(2).toList()),
        isFalse);
    expect(
        valid(PineWitnessDrawingKind.positionScenario, pair, starts), isFalse);
    expect(
        valid(PineWitnessDrawingKind.timeRange,
            (first: a, last: (openUtcMs: starts[0], price: 109)), starts),
        isFalse);
    expect(
        valid(PineWitnessDrawingKind.priceRange,
            (first: a, last: (openUtcMs: starts[2], price: a.price)), starts),
        isFalse);
    final negative = (first: a, last: (openUtcMs: starts[2], price: -2.0));
    expect(valid(PineWitnessDrawingKind.trend, negative, starts), isTrue);
    expect(
        valid(PineWitnessDrawingKind.trend, negative, starts,
            logarithmic: true),
        isFalse);
  });
  test('Gann and Fibonacci edits preserve nondegenerate raw calibration', () {
    for (final kind in [
      PineWitnessDrawingKind.gannBox,
      PineWitnessDrawingKind.gannFan,
      PineWitnessDrawingKind.fibonacci,
    ]) {
      const floor = 104.125, ceiling = 112.125;
      final point1 = (openUtcMs: starts[0], price: floor);
      final point2 = (openUtcMs: starts[2], price: ceiling);
      bool accepts(PineWitnessAnchor a, PineWitnessAnchor b,
              {bool log = false}) =>
          PineDrawingMarketCoordinates.validAnchors(kind, [a, b], starts,
              logarithmic: log);
      expect(accepts(point1, point2), isTrue);
      expect(accepts(point1, (openUtcMs: starts[0], price: ceiling)), isFalse);
      expect(accepts(point1, (openUtcMs: starts[1], price: floor)), isFalse);
      expect(accepts(point1, (openUtcMs: starts[1], price: -1.0), log: true),
          isFalse);
      expect(
          accepts((openUtcMs: starts[0], price: -1.7e308),
              (openUtcMs: starts[2], price: 1.7e308)),
          isFalse);
    }
  });

  test('Fib projection basis is required and must be a revealed exact open', () {
    final a = (openUtcMs: starts[0], price: 98.0);
    final b = (openUtcMs: starts[1], price: 118.0);
    final basis = (openUtcMs: starts[2], price: 108.0);
    for (final kind in [
      PineWitnessDrawingKind.fibExtension,
      PineWitnessDrawingKind.trendFibTime,
    ]) {
      bool accepts(List<PineWitnessAnchor> points, List<int> disclosed,
              {bool log = false}) =>
          PineDrawingMarketCoordinates.validAnchors(kind, points, disclosed,
              logarithmic: log);
      expect(accepts([a, b, basis], starts), isTrue);
      expect(accepts([b, a, basis], starts), isTrue); // signed, not sorted
      expect(accepts([a, b, basis], starts.take(2).toList()), isFalse);
      expect(accepts([a, b], starts), isFalse);
      expect(accepts([a, b, (openUtcMs: starts[2], price: 0.0)], starts,
          log: true), isFalse);
      final line = PineWitnessTrend(a, b, channelAnchor: basis, kind: kind);
      expect(PineDrawingMarketCoordinates.anchors(line), [a, b, basis]);
    }
    expect(PineDrawingMarketCoordinates.validAnchors(
        PineWitnessDrawingKind.fibTimeZone, [a, b], starts,
        logarithmic: false), isTrue);
  });

  test('manual triangle validates three exact revealed vertices and shelf round trip', () {
    const kind = PineWitnessDrawingKind.triangle;
    final a = (openUtcMs: starts[0], price: 100.0);
    final b = (openUtcMs: starts[1], price: 104.0);
    final c = (openUtcMs: starts[2], price: 103.125);
    bool valid(List<PineWitnessAnchor> points, List<int> times, {bool log=false}) =>
        PineDrawingMarketCoordinates.validAnchors(kind, points, times, logarithmic: log);
    expect(valid([a,b,c], starts), isTrue);
    expect(valid([a,b,c], starts, log:true), isTrue);
    expect(valid([a,b,c], starts.take(2).toList()), isFalse);
    expect(valid([a,b,b], starts), isFalse);
    expect(valid([a,b,(openUtcMs: c.openUtcMs, price:108.0)], starts), isFalse);
    expect(valid([a,b,(openUtcMs: c.openUtcMs, price:0.0)], starts,log:true), isFalse);
    const scope = (symbol:'BTCUSDT', timeframe:'5m');
    final triangle = PineWitnessTrend(a,b,kind:kind,channelAnchor:c,palette:2);
    final restored = PineDrawingShelfCodec.decode(scope,
        PineDrawingShelfCodec.encode(scope,[triangle],starts),starts).single;
    expect(PineDrawingMarketCoordinates.anchors(restored), [a,b,c]);
    expect(restored.palette,2);
  });

  test('exact raw channels honor actual rail rules and preserve the v1 shelf', () {
    const times = [1000000,1005000,1100000]; // a 95-second UTC gap, still adjacent bars
    const a = (openUtcMs:1000000,price:100.0);
    const b = (openUtcMs:1005000,price:104.0);
    const onBase = (openUtcMs:1100000,price:108.0);
    const away = (openUtcMs:1100000,price:110.125);
    const scope=(symbol:'BTCUSDT',timeframe:'5m');
    for (final kind in [PineWitnessDrawingKind.priceChannel,
        PineWitnessDrawingKind.disjointChannel,PineWitnessDrawingKind.flatChannel]) {
      bool valid(List<PineWitnessAnchor> p,{List<int> bars=times,bool log=false}) =>
          PineDrawingMarketCoordinates.validAnchors(kind,p,bars,logarithmic:log);
      expect(valid([a,b,away]),isTrue);
      expect(valid([a,b,away],log:true),isTrue);
      expect(valid([a,b,onBase]),kind==PineWitnessDrawingKind.flatChannel);
      expect(valid([a,b,away],bars:times.take(2).toList()),isFalse);
      expect(valid([a,(openUtcMs:a.openUtcMs,price:104.0),away]),isFalse);
      expect(valid([a,b,(openUtcMs:away.openUtcMs,price:0.0)],log:true),isFalse);
      if (kind==PineWitnessDrawingKind.flatChannel) {
        expect(valid([a,(openUtcMs:b.openUtcMs,price:a.price),away]),isFalse);
      }
      final line=PineWitnessTrend(a,b,kind:kind,channelAnchor:away,
          palette:2,channelExtendRight:true);
      final saved=PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope,[line],times),times).single;
      expect(PineDrawingMarketCoordinates.anchors(saved),[a,b,away]);
      expect(saved.palette,2);
      expect(saved.channelExtendRight,isTrue);
    }
  });

  test('exact curve controls retain authored order and raw values in shelf', () {
    const opens = [1000000, 1005000, 1010000, 1015000];
    const a = (openUtcMs: 1000000, price: 100.0);
    const b = (openUtcMs: 1000000, price: 104.0);
    const c = (openUtcMs: 1015000, price: 109.875);
    const d = (openUtcMs: 1005000, price: 99.125);
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    for (final kind in [
      PineWitnessDrawingKind.curve, PineWitnessDrawingKind.doubleCurve,
    ]) {
      final points = [a, b, c, if (kind == PineWitnessDrawingKind.doubleCurve) d];
      bool valid(List<PineWitnessAnchor> p, List<int> t) =>
          PineDrawingMarketCoordinates.validAnchors(kind, p, t, logarithmic: true);
      expect(valid(points, opens), isTrue);
      expect(valid([a, a, ...points.skip(2)], opens), isFalse);
      expect(valid(points, opens.take(3).toList()), isFalse);
      expect(valid(points.take(points.length - 1).toList(), opens), isFalse);
      if (kind == PineWitnessDrawingKind.doubleCurve) {
        expect(valid([a, b, c, (openUtcMs: d.openUtcMs, price: 0.0)], opens), isFalse);
        expect(valid([a, b, c, (openUtcMs: d.openUtcMs + 1, price: d.price)], opens), isFalse);
      }
      final line = PineWitnessTrend(a, b, kind: kind, channelAnchor: c,
          fourthAnchor: points.length == 4 ? d : null, palette: 2);
      final restored = PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope, [line], opens), opens).single;
      expect(PineDrawingMarketCoordinates.anchors(restored), orderedEquals(points));
      expect(restored.palette, 2);
    }
  });

  test('single-point annotation coordinates round trip in v1 without changing note', () {
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    final source = (openUtcMs: starts[1], price: 109.125678);
    for (final kind in [
      PineWitnessDrawingKind.priceLabel,
      PineWitnessDrawingKind.pin,
      PineWitnessDrawingKind.chartText,
    ]) {
      bool valid(List<PineWitnessAnchor> points, {bool log = false}) =>
          PineDrawingMarketCoordinates.validAnchors(kind, points, starts,
              logarithmic: log);
      expect(valid([source]), isTrue);
      expect(valid([source, source]), isFalse);
      expect(valid([(openUtcMs: source.openUtcMs + 1, price: source.price)]), isFalse);
      expect(valid([(openUtcMs: source.openUtcMs, price: double.infinity)]), isFalse);
      expect(valid([(openUtcMs: source.openUtcMs, price: 0.0)], log: true), isFalse);
      final item = PineWitnessTrend(source, source, kind: kind, palette: 2,
          note: kind == PineWitnessDrawingKind.priceLabel ? '' : 'existing note');
      final encoded = PineDrawingShelfCodec.encode(scope, [item], starts);
      final restored = PineDrawingShelfCodec.decode(scope, encoded, starts).single;
      expect(PineDrawingMarketCoordinates.anchors(restored), [source]);
      expect(restored.last, source);
      expect(restored.palette, item.palette);
      expect(restored.note, item.note);
    }
    expect(PineWitnessDrawingKind.anchoredText.hasExactMarketCoordinates, isFalse);
  });

  test('harmonic exact pivots keep original price, leg order, and v1 shape', () {
    const ticks = [1000000, 1005000, 1010000, 1015000, 1020000];
    const prices = [100.0, 112.0, 105.0, 118.0, 114.125];
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    for (final kind in [
      PineWitnessDrawingKind.abcd, PineWitnessDrawingKind.xabcd, PineWitnessDrawingKind.cypher,
    ]) {
      final pivots = [
        for (var i = 0; i < kind.patternLabels.length; i++)
          (openUtcMs: ticks[i], price: prices[i]),
      ];
      bool valid(List<PineWitnessAnchor> p, List<int> t, {bool log = false}) =>
          PineDrawingMarketCoordinates.validAnchors(kind, p, t, logarithmic: log);
      expect(valid(pivots, ticks, log: true), isTrue);
      expect(valid(pivots, ticks.take(pivots.length - 1).toList()), isFalse);
      expect(valid([...pivots]..[1] = pivots.first, ticks), isFalse);
      expect(valid([...pivots]..[2] = (openUtcMs: ticks[2], price: 113.0), ticks), isFalse);
      expect(valid([...pivots]..[0] = (openUtcMs: ticks[0], price: 0.0), ticks, log: true), isFalse);
      final item = PineWitnessTrend(pivots[0], pivots[1], kind: kind,
          channelAnchor: pivots[2], fourthAnchor: pivots[3],
          fifthAnchor: pivots.length == 5 ? pivots[4] : null, palette: 2);
      final restored = PineDrawingShelfCodec.decode(scope,
          PineDrawingShelfCodec.encode(scope, [item], ticks), ticks).single;
      expect(PineDrawingMarketCoordinates.anchors(restored), orderedEquals(pivots));
      expect(restored.palette, 2);
      expect(PineHarmonicGeometry.measure(restored, ticks), isNotEmpty);
    }
  });

  test('all Elliott pivots must be revealed, ordered and valid together', () {
    final opens = [for (var i = 0; i < 8; i++) 1000000 + i * 5000];
    final points = [
      for (var i = 0; i < 6; i++) (openUtcMs: opens[i], price: 100.0 + i),
    ];
    const kind = PineWitnessDrawingKind.elliottTripleCombo;
    bool valid(List<PineWitnessAnchor> p, {List<int>? visible, bool log = false}) =>
        PineDrawingMarketCoordinates.validAnchors(kind, p, visible ?? opens,
            logarithmic: log);
    expect(valid(points), isTrue);
    expect(valid(points, visible: opens.take(5).toList()), isFalse);
    expect(valid(points.take(4).toList()), isFalse);
    expect(valid([...points]..[2] = points[1]), isFalse);
    expect(valid([...points]..[2] = (openUtcMs: opens[2] + 1, price: 102.0)),
        isFalse);
    expect(valid([...points]..[2] = (openUtcMs: opens[2], price: 0.0), log: true),
        isFalse);
    final source = PineWitnessTrend(points.first, points[1], kind: kind,
        extraPathAnchors: points.skip(2).toList(), palette: 2);
    expect(PineDrawingMarketCoordinates.anchors(source), points);
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    final restored = PineDrawingShelfCodec.decode(scope,
        PineDrawingShelfCodec.encode(scope, [source], opens), opens).single;
    expect(PineDrawingMarketCoordinates.anchors(restored), points);
    expect(restored.palette, 2);
  });

  test(
      'accepted exact edits keep v1 candle prices and style without a new format',
      () {
    const scope = (symbol: 'BTCUSDT', timeframe: '5m');
    final first = (openUtcMs: starts.first, price: 105.1256789);
    final last = (openUtcMs: starts.last, price: 110.8754321);
    final initial = PineWitnessTrend(first, last,
        kind: PineWitnessDrawingKind.ray,
        palette: 2,
        pattern: PineWitnessLinePattern.dashed);
    final changed =
        initial.copyWith(first: (openUtcMs: starts[1], price: 102.123456789));
    final restored = PineDrawingShelfCodec.decode(scope,
            PineDrawingShelfCodec.encode(scope, [changed], starts), starts)
        .single;
    expect(restored.first, changed.first);
    expect(restored.last, last);
    expect(restored.palette, initial.palette);
    expect(restored.pattern, initial.pattern);
  });
}
