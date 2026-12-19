import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_closed_candles.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_history_jump.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

void main() {
  final wall = DateTime.utc(2026, 12, 13, 13, 42);
  DateTime clock() => wall;
  testWidgets('UTC date chooser never submits invalid or open candles',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.pumpWidget(MaterialApp(home: Material(
      child: Builder(builder: (context) {
        return TextButton(
          child: const Text('Open history chooser'),
          onPressed: () async => selected = await showPreview34HistoryJump(
              context,
              interval: '5m',
              clock: clock),
        );
      }),
    )));
    await tester.tap(find.text('Open history chooser'));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('preview34-history-date-input'));
    final submit = find.byKey(const Key('preview34-history-date-submit'));
    await tester.enterText(input, '2026-02-30');
    await tester.pump();
    expect(tester.widget<PreviewRow>(submit).onTap, isNull);
    expect(find.text('This date or time is not valid.'), findsOneWidget);
    await tester.enterText(input, '2026-12-13 13:42');
    await tester.pump();
    expect(tester.widget<PreviewRow>(submit).onTap, isNull);
    expect(find.text('This candle has not closed yet.'), findsOneWidget);
    await tester.enterText(input, '٢٠٢٦-١٢-١٣ ١٢:١٧');
    await tester.pump();
    expect(find.text('2026-12-13 12:15 UTC · 5m'), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(selected?.openUtcMs,
        DateTime.utc(2026, 12, 13, 12, 15).millisecondsSinceEpoch);
  });

  testWidgets('UTC shortcuts preview exact closed boundaries before commit',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Material(
      child: Builder(builder: (context) {
        return TextButton(
          child: const Text('Open history chooser'),
          onPressed: () async => selected = await showPreview34HistoryJump(
              context,
              interval: '1D',
              clock: clock),
        );
      }),
    )));
    await tester.tap(find.text('Open history chooser'));
    await tester.pumpAndSettle();

    final submit = find.byKey(const Key('preview34-history-date-submit'));
    final preset = find.byKey(const Key('preview34-history-date-preset-0'));
    await tester.tap(preset);
    await tester.pumpAndSettle();
    expect(selected, isNull, reason: 'presets never commit a history request');
    expect(find.text('2026-12-12 00:00 UTC · 1D'), findsOneWidget);
    expect(
        tester
            .widget<Text>(
                find.byKey(const Key('preview34-history-date-closes')))
            .data,
        contains('2026-12-13 00:00 UTC'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(
        selected?.openUtcMs, DateTime.utc(2026, 12, 12).millisecondsSinceEpoch);
    expect(selected?.closeUtcMs,
        DateTime.utc(2026, 12, 13).millisecondsSinceEpoch);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic sheet keeps UTC field left-to-right and keyboard submits',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Material(child: Builder(builder: (context) {
        return TextButton(
          child: const Text('فتح'),
          onPressed: () async => selected = await showPreview34HistoryJump(
              context,
              interval: '5m',
              clock: clock),
        );
      })),
    ));
    await tester.tap(find.text('فتح'));
    await tester.pumpAndSettle();
    expect(find.text('اختصارات التاريخ'), findsOneWidget);
    final input = find.byKey(const Key('preview34-history-date-input'));
    expect(tester.widget<TextField>(input).textDirection, TextDirection.ltr);
    await tester.enterText(input, '٢٠٢٦-١٢-١٣ ١٢:١٧');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(selected?.closeUtcMs,
        DateTime.utc(2026, 12, 13, 12, 20).millisecondsSinceEpoch);
  });

  test('UTC validation distinguishes invalid date, format and an open bar', () {
    Preview34HistoryTarget? parse(String value, String interval) =>
        Preview34HistoryTarget.parse(value, interval: interval, nowUtc: wall);
    expect(parse('2026-02-30', '5m'), isNull);
    expect(parse('2026-12-13 13:39', '5m')?.closeUtcMs,
        DateTime.utc(2026, 12, 13, 13, 40).millisecondsSinceEpoch);
    expect(parse('2026-12-13 13:40', '5m'), isNull);
    expect(parse('۲۰۲۶-۱۲-۱۳T۱۳:۳۹', '5m')?.closeUtcMs,
        DateTime.utc(2026, 12, 13, 13, 40).millisecondsSinceEpoch);
  });

  testWidgets('calendar and clock set a draft without loading a candle',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.binding.setSurfaceSize(const Size(360, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
        child: const Text('Open calendar'),
        onPressed: () async => selected = await showPreview34HistoryJump(
            context,
            interval: '5m',
            clock: clock),
      ),
    ))));
    await tester.tap(find.text('Open calendar'));
    await tester.pumpAndSettle();
    Finder by(String value) => find.byKey(ValueKey(value));

    await tester.tap(by('preview34-history-calendar'));
    await tester.pumpAndSettle();
    final future = by('preview34-calendar-day-2026-12-14');
    expect(tester.widget<PreviewAction>(future).onPressed, isNull);
    await tester.tap(by('preview34-calendar-month--1'));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    final day = by('preview34-calendar-day-2026-11-21');
    await tester.ensureVisible(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('2026-11-21 13:35 UTC · 5m'), findsOneWidget);

    await tester.tap(by('preview34-history-choose-time'));
    await tester.pumpAndSettle();
    await tester.enterText(by('preview34-history-calendar-hour'), '12');
    await tester.enterText(by('preview34-history-calendar-minute'), '61');
    await tester.tap(by('preview34-history-calendar-time-accept'));
    await tester.pumpAndSettle();
    expect(
        find.text('Enter a valid time for a closed candle.'), findsOneWidget);
    await tester.enterText(by('preview34-history-calendar-minute'), '17');
    await tester.tap(by('preview34-history-calendar-time-accept'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('2026-11-21 12:15 UTC · 5m'), findsOneWidget);
    await tester.ensureVisible(by('preview34-history-date-submit'));
    await tester.tap(by('preview34-history-date-submit'));
    await tester.pumpAndSettle();
    expect(selected?.closeUtcMs,
        DateTime.utc(2026, 11, 21, 12, 20).millisecondsSinceEpoch);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar preserves time unless clamped to last closed candle',
      (tester) async {
    Preview34HistoryTarget? selected;
    await tester.binding.setSurfaceSize(const Size(360, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        child: const Text('Open boundary calendar'),
        onPressed: () async => selected = await showPreview34HistoryJump(
          context, interval: '5m', clock: clock),
      ),
    ))));
    await tester.tap(find.text('Open boundary calendar'));
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(ValueKey(key));
    final input = by('preview34-history-date-input');
    await tester.enterText(input, '2026-12-12 21:00');
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-history-calendar'));
    await tester.pumpAndSettle();
    final today = by('preview34-calendar-day-2026-12-13');
    await tester.ensureVisible(today);
    await tester.tap(today);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '2026-12-13 13:35');
    expect(selected, isNull);
    final submit = by('preview34-history-date-submit');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(selected?.openUtcMs, DateTime.utc(2026, 12, 13, 13, 35).millisecondsSinceEpoch);
    expect(selected?.closeUtcMs, DateTime.utc(2026, 12, 13, 13, 40).millisecondsSinceEpoch);
  });

  testWidgets('calendar reaches 2017 directly and respects archive origin',
      (tester) async {
    Preview34HistoryTarget? selected;
    final first = DateTime.utc(2017, 8, 17, 4).millisecondsSinceEpoch;
    await tester.binding.setSurfaceSize(const Size(320, 550));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
        child: const Text('Open archive calendar'),
        onPressed: () async => selected = await showPreview34HistoryJump(
          context,
          interval: '5m',
          clock: clock,
          firstOpenUtcMs: first,
          initialOpenUtcMs: DateTime.utc(2025, 12).millisecondsSinceEpoch,
        ),
      ),
    ))));
    await tester.tap(find.text('Open archive calendar'));
    await tester.pumpAndSettle();
    Finder by(String value) => find.byKey(ValueKey(value));
    final input = by('preview34-history-date-input');
    expect(
        tester.widget<TextField>(input).controller!.text, '2025-12-01 00:00');
    await tester.enterText(input, '2017-08-17 03:59');
    await tester.pumpAndSettle();
    expect(find.text('This position is before the admitted archive.'),
        findsOneWidget);
    await tester.tap(by('preview34-history-calendar'));
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-calendar-month-label'));
    await tester.pumpAndSettle();
    await tester.tap(by('preview34-calendar-year-2017'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<PreviewAction>(by('preview34-calendar-pick-month-7'))
            .onPressed,
        isNull);
    await tester.tap(by('preview34-calendar-pick-month-8'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<PreviewAction>(by('preview34-calendar-day-2017-8-16'))
            .onPressed,
        isNull);
    await tester.ensureVisible(by('preview34-calendar-day-2017-8-17'));
    await tester.tap(by('preview34-calendar-day-2017-8-17'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(input).controller!.text, '2017-08-17 04:00');
    await tester.ensureVisible(by('preview34-history-date-submit'));
    await tester.tap(by('preview34-history-date-submit'));
    await tester.pumpAndSettle();
    expect(selected?.openUtcMs, first);
    expect(tester.takeException(), isNull);
  });

  test('loaded matching closed prefix reuses exact rows, never later bars',
      () async {
    final target = Preview34HistoryTarget.parse('2026-12-13 12:17',
        interval: '5m', nowUtc: wall)!;
    final bars = List.generate(3, (i) {
      final time = target.openUtcMs - 300000 + i * 300000;
      return PineChartCandle(
        const TradeCandle(100, 103, 99, 102, sourceVolume: 8),
        time,
        time + 300000,
      );
    });
    final api = Preview34ClosedCandles(
      client: MockClient((_) async => throw StateError('unexpected HTTP')),
      clock: clock,
    );
    addTearDown(api.close);
    final result = await loadPreview34BinanceHistoryJump(
      const TradeSymbol(
          'BTCUSDT', 'Bitcoin', InstrumentKind.crypto, TradeSource.binance),
      '5m',
      api,
      target,
      clock: clock,
      current: PreviewFixture(
          'Verified source', 'BINANCE:BTCUSDT', '5', bars, const [], null),
    );
    expect(result.candles, hasLength(2));
    expect(result.candles.last, same(bars[1]));
    expect(result.candles.last.closeUtcMs, target.closeUtcMs);
    expect(result.script, isNull);
    expect(result.feeds, isEmpty);
  });
}
