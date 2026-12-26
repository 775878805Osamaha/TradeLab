import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/causal_market_event_tape.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_line_break_panel.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

typedef Event = ({int source, int utc, int display});

CausalMarketEventTape<int, Event> tape(List<int> source, List<Event> events) =>
    CausalMarketEventTape<int, Event>(
        source: source,
        events: events,
        timestampOfSource: (v) => v,
        sourceOrdinalOf: (e) => e.source,
        sourceUtcOf: (e) => e.utc);

void main() {
  const times = [100, 100, 100, 110, 120];
  const events = [
    (source: 1, utc: 100, display: 11),
    (source: 1, utc: 100, display: 12),
    (source: 2, utc: 100, display: 9),
    (source: 4, utc: 120, display: 6),
  ];

  test('exact reversible mapping separates same UTC and same-source events',
      () {
    final t = tape(times, events);
    expect(List.generate(6, t.visibleCount), [0, 0, 2, 3, 3, 4]);
    final first = t.addressAt(0, revealedSourceCount: 2)!;
    final second = t.addressAt(1, revealedSourceCount: 2)!;
    expect((first.sourceOrdinal, first.sourceUtcMs, first.intraSourceOrdinal),
        (1, 100, 0));
    expect(
        (second.sourceOrdinal, second.sourceUtcMs, second.intraSourceOrdinal),
        (1, 100, 1));
    expect(t.resolve(second, revealedSourceCount: 2)!.display.display, 12);
    expect(t.resolve(second, revealedSourceCount: 1), isNull);
    expect(t.addressAt(2, revealedSourceCount: 2), isNull);
    expect(t.addressAt(2, revealedSourceCount: 3)!.sourceOrdinal, 2);
    expect(
        t.addressForSource(
            sourceOrdinal: 3,
            sourceUtcMs: 110,
            intraSourceOrdinal: 0,
            revealedSourceCount: 5),
        isNull);
    expect(
        t.addressForSource(
            sourceOrdinal: 1,
            sourceUtcMs: 101,
            intraSourceOrdinal: 0,
            revealedSourceCount: 5),
        isNull);
    expect(t.resolve(second, revealedSourceCount: 5)!.eventIndex, 1);
    expect(t.resolve(second, revealedSourceCount: 5)!.market, 100);
    expect(tape(times, events).resolve(second, revealedSourceCount: 5), isNull);
    expect(() => t.visibleCount(6), throwsRangeError);
  });

  test('order, witness and bounds validated before publication', () {
    expect(() => tape(times, [...events.reversed]), throwsFormatException);
    expect(() => tape(times, [(source: 2, utc: 101, display: 6)]),
        throwsFormatException);
    expect(() => tape(times, [(source: 5, utc: 120, display: 6)]),
        throwsFormatException);
    expect(() => tape([101, 100], []), throwsFormatException);
    final input = [...times];
    final projected = tape(input, [...events]);
    input.fillRange(0, input.length, 999);
    expect(projected.source, times);
    expect(projected.source.clear, throwsUnsupportedError);
  });

  testWidgets(
      'Line Break panel cuts events on rewind and preserves an exact old selection',
      (t) async {
    final candles = [
      for (final (i, v)
          in [100.0, 105.0, 110.0, 102.0, 99.0, 96.0, 98.0, 116.0].indexed)
        PineChartCandle(TradeCandle(v - 1, v + 2, v - 3, v),
            i * 60000, (i + 1) * 60000),
    ];
    Future<void> reveal(int count) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
        child: Preview34LineBreakPanel(
            symbol: 'BTCUSDT', source: candles, revealedSourceCount: count),
      ))));
      await t.pumpAndSettle();
    }

    String raw() => t
        .widget<Text>(
            find.byKey(const Key('preview34-line-break-market-close')))
        .data!;
    await reveal(candles.length);
    expect(raw(), contains('116.0'));
    final toggle = find.byKey(const Key('preview34-line-break-source-details'));
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    String details(String field) => t.widget<Text>(find.byKey(
        Key('preview34-line-break-original-$field'))).data!;
    expect(details('high'), contains('118.0'));
    expect(details('open'), contains('115.0'));
    await reveal(4);
    expect(details('high'), contains('112.0'));
    expect(details('low'), contains('107.0'));
    expect(find.textContaining('118.0'), findsNothing);
    expect(find.text('1970-01-01T00:02:00.000Z'), findsOneWidget);
    expect(raw(), contains('110.0'));
    expect(find.textContaining('116.0'), findsNothing);
    await reveal(3);
    expect(raw(), contains('110.0'));
    await reveal(candles.length);
    expect(raw(), contains('110.0'),
        reason: 'preserves the still-visible source witness');
    final next = find.byKey(const Key('preview34-line-break-witness-next'));
    await t.ensureVisible(next);
    await t.tap(next);
    await t.pumpAndSettle();
    expect(details('high'), contains('101.0'));
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-line-break-original-candle')),
        findsNothing);
  });
  testWidgets('last 480 event window retains exact source anchor', (t) async {
    final source = [
      for (var i = 0; i < 520; i++)
        PineChartCandle(TradeCandle(100.0 + i, 100.0 + i, 100.0 + i, 100.0 + i),
            i * 60000, (i + 1) * 60000),
    ];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: Preview34LineBreakPanel(symbol: 'BTCUSDT', source: source),
    ))));
    await t.pumpAndSettle();
    expect(find.text('Showing 480 of 519 lines'), findsOneWidget);
    expect(find.text('Original market close: 619.0'), findsOneWidget);
    // The display index starts at zero on this scroll viewport; the selected
    // raw source remains event 519 rather than source 479 or 480.
    expect(t.takeException(), isNull);
  });
}
