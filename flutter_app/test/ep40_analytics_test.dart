import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_analytics.dart';
import 'package:tradelab_flutter/engineering_preview/ep40_market.dart';

const base = 1735689600000; // 2025-01-01 00:00 UTC, synthetic values only.
const minute = Duration.millisecondsPerMinute;
const day = Duration.millisecondsPerDay;

Ep40Candle bar(int i, {double close = 10, int? ticks = 1, int step = minute}) =>
    Ep40Candle(
      timestamp: base + step * i,
      open: close,
      high: close + 1,
      low: close - 1,
      close: close,
      ticks: ticks,
    );

const first = Ep40Candle(
  timestamp: base, open: 9, high: 13, low: 8, close: 12, ticks: 2,
);
const second = Ep40Candle(
  timestamp: base + minute, open: 17, high: 20, low: 14, close: 20, ticks: 3,
);

Ep40AnchorStudy snapshot(
  List<Ep40Candle> rows,
  Ep40Anchor anchor, {
  int? through,
  int? now,
  String period = 'M1',
  bool closeOnly = false,
}) =>
    Ep40AnchorStudy.compute(
      rows,
      period,
      anchor,
      through: through ?? rows.length - 1,
      nowUtcMs: now ?? base + 7 * day,
      closeOnly: closeOnly,
      lookback: 2,
    );

void main() {
  test('HLC3 and close use broker tick weights and a selectable anchor', () {
    const data = [first, second];
    final low = snapshot(data, Ep40Anchor.low);
    expect(low.status, Ep40StudyStatus.ready);
    expect(low.startMs, base);
    expect(low.asOfMs, base + 2 * minute);
    expect(low.value, closeTo((11 * 2 + 18 * 3) / 5, 1e-12));
    expect(snapshot(data, Ep40Anchor.low, closeOnly: true).value,
        closeTo((12 * 2 + 20 * 3) / 5, 1e-12));
    for (final mode in [Ep40Anchor.high, Ep40Anchor.peakTicks]) {
      final result = snapshot(data, mode);
      expect(result.startMs, base + minute);
      expect(result.value, closeTo(18, 1e-12));
    }
  });

  test('as-of replay is prefix stable and ties choose the most recent bar', () {
    final rows = [bar(0, close: 12), bar(1), bar(2, close: 1000)];
    final early = snapshot(rows, Ep40Anchor.high, through: 1);
    final short = snapshot(rows.sublist(0, 2), Ep40Anchor.high);
    expect(early.startMs, base);
    expect(early.value, short.value);
    expect(early.closes, [12, 10]);
    expect(snapshot(rows, Ep40Anchor.high).startMs, base + 2 * minute);
    for (final mode in [Ep40Anchor.high, Ep40Anchor.low, Ep40Anchor.peakTicks]) {
      expect(snapshot([bar(0), bar(1)], mode).startMs, base + minute);
    }
  });

  test('UTC day selection requires actual midnight and contiguous closed bars', () {
    final rows = List.generate(26, (i) => bar(i, step: 60 * minute));
    final today = snapshot(rows, Ep40Anchor.utcOpen, period: 'H1');
    final previous = snapshot(rows, Ep40Anchor.priorUtcOpen, period: 'H1');
    expect(today.startMs, base + day);
    expect(today.closes.length, 2);
    expect(previous.startMs, base);
    expect(previous.closes.length, 26);
    expect(snapshot(rows.sublist(1), Ep40Anchor.priorUtcOpen, period: 'H1').status,
        Ep40StudyStatus.history);
    expect(snapshot([bar(0), bar(2)], Ep40Anchor.low).status, Ep40StudyStatus.gap);
    expect(snapshot([bar(0), bar(0)], Ep40Anchor.high).value, isNull);
    expect(snapshot(const [first, second], Ep40Anchor.low,
        now: base + 2 * minute - 1).status, Ep40StudyStatus.invalid);
  });

  test('partial or zero tick evidence cannot fabricate an average', () {
    final unknown = [bar(0), bar(1, close: 12, ticks: null)];
    final zero = [bar(0, ticks: 0), bar(1, ticks: 0)];
    for (final values in [unknown, zero]) {
      for (final mode in [Ep40Anchor.low, Ep40Anchor.peakTicks]) {
        final result = snapshot(values, mode);
        expect(result.status, Ep40StudyStatus.ticks);
        expect(result.value, isNull);
      }
    }
    expect(snapshot([bar(0), bar(1, close: 12, ticks: 0)], Ep40Anchor.low).value,
        closeTo(10, 1e-12));
    expect(snapshot([bar(0), bar(1, ticks: -1)], Ep40Anchor.low).status,
        Ep40StudyStatus.invalid);
  });

  Widget screen(List<Ep40Candle> history, {bool ar = false}) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 312,
              child: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(ar ? 1.35 : 1.0)),
                child: Ep40Analytics(history: history, period: 'M1', arabic: ar),
              ),
            ),
          ),
        ),
      );

  testWidgets('selecting an extreme updates the calculation and replay closes',
      (tester) async {
    final rows = List.generate(50, (i) => bar(i, close: 10.0 + i));
    await tester.pumpWidget(screen(rows));
    final result = find.byKey(const Key('ep40-anchor-value'));
    expect(tester.widget<Text>(result).data, 'VWAP  59.0');
    await tester.tap(find.byKey(const Key('ep40-anchor-low')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(result).data, 'VWAP  49.5');
    final slider = find.byKey(const Key('ep40-replay-close'));
    await tester.ensureVisible(slider);
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(result).data, isNot('VWAP  49.5'));
    final latest = find.byKey(const Key('ep40-replay-latest'));
    await tester.ensureVisible(latest);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(result).data, 'VWAP  49.5');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic narrow layout reports missing history and missing ticks',
      (tester) async {
    await tester.pumpWidget(screen(const [], ar: true));
    final scope = tester.element(find.byKey(const Key('ep40-analytics')));
    expect(Directionality.of(scope), TextDirection.rtl);
    expect(find.text('يلزم سجل أطول من الشموع المغلقة'), findsOneWidget);
    await tester.pumpWidget(screen(
      List.generate(25, (i) => bar(i, ticks: null)),
      ar: true,
    ));
    expect(find.text('عدد التحديثات غير متاح أو يساوي صفراً'), findsOneWidget);
    expect(find.byKey(const Key('ep40-anchor-value')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
