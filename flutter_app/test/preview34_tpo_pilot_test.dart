import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_tpo_rest.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_tpo_pilot.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/engineering_preview/preview_fixture.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';

const _start = 1764583200000;
const _end = _start + 600000;
const _root = Key('tpo-pilot-evidence');
const _meta = {
  'symbols': [
    {
      'symbol': 'ETHUSDT',
      'status': 'TRADING',
      'isSpotTradingAllowed': true,
      'filters': [
        {'filterType': 'PRICE_FILTER', 'tickSize': '0.01000000'}
      ]
    },
  ],
};
final _local = [
  for (final (i, v) in [
    (-220, '2839.10'),
    (0, '2838.95'),
    (31, '2839.32'),
    (750, '2839.32'),
    (12000, '2840.11'),
    (15390, '2840.23'),
    (290000, '2840.10'),
    (299999, '2839.03'),
    (300000, '2839.08'),
    (320000, '2839.32'),
    (560777, '2840.22'),
    (600000, '2839.21'),
  ].indexed)
    {
      'a': 1000 + i,
      'f': 2100 + i,
      'l': 2100 + i,
      'T': _start + v.$1,
      'p': v.$2,
      'q': '0.0100',
      'm': i.isOdd
    },
];

Future<BinanceTpoRestReceipt> _qualified(
  Preview34TpoRequest request, {
  String? path,
  bool Function()? current,
  Future<void>? abort,
}) async {
  final data = path == null
      ? null
      : jsonDecode(File('$path/profile-5m.json').readAsStringSync()) as Map;
  final rows = data == null
      ? _local
      : (data['rows'] as List).cast<Map<String, dynamic>>();
  final client = MockClient((request) async {
    final query = request.url.queryParameters;
    final Object payload;
    if (request.url.path.endsWith('exchangeInfo')) {
      payload = _meta;
    } else if (query.containsKey('fromId')) {
      final first = int.parse(query['fromId']!);
      payload = rows
          .where((r) => (r['a'] as int) >= first)
          .take(int.parse(query['limit']!))
          .toList();
    } else if (query['limit'] == '1') {
      payload = [rows.last];
    } else {
      payload = [rows.first];
    }
    return http.Response(jsonEncode(payload), 200);
  });
  try {
    return await BinanceTpoRest.load(
        symbol: 'ETHUSDT',
        startUtcMs: request.startUtcMs,
        endUtcMs: request.startUtcMs + 600000,
        blockMinutes: 5,
        rowTicks: request.rowTicks,
        client: client,
        current: current,
        abort: abort,
        clock: () => DateTime.fromMillisecondsSinceEpoch(_end + 30000));
  } finally {
    client.close();
  }
}

Widget _app(
  ValueNotifier<TradeSymbol?> symbols,
  Preview34TpoLoader load, {
  String? font,
}) {
  final candles = [
    for (var i = 0; i < 7; i++)
      PineChartCandle(TradeCandle(100, 102, 99, 101), _start + i * 60000,
          _start + (i + 1) * 60000)
  ];
  return RepaintBoundary(
      key: _root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: font),
        home: Scaffold(
            body: Preview34ChartScreen(
          active: true,
          symbols: symbols,
          onImmersive: (_) {},
          onAccount: () {},
          loadTpo: load,
          loadMarket: (symbol, interval) async => PreviewFixture('Test fixture',
              'BINANCE:${symbol.code}', interval, candles, const [], null),
          loadOlderMarket: (symbol, interval, _) async => PreviewFixture(
              'Test fixture',
              'BINANCE:${symbol.code}',
              interval,
              [],
              const [],
              null),
        )),
      ));
}

final _tile = find.byKey(const Key('preview34-type-timePriceOpportunity'));
final _ordinary = find.byKey(const Key('preview34-canvas-area'));

Future<void> _selectMarket(
    WidgetTester t, ValueNotifier<TradeSymbol?> symbols, String code,
    {bool settle = true}) async {
  symbols.value = tradeSymbols.firstWhere((s) => s.code == code);
  final label = find.text(code);
  for (var i = 0; i < 8 && label.evaluate().isEmpty; i++) {
    t.binding.scheduleFrame();
    await t.pump(const Duration(milliseconds: 80));
  }
  expect(label, findsWidgets);
  if (settle) await t.pumpAndSettle();
}

Future<void> _picker(WidgetTester t) async {
  await t.tap(find.byKey(const Key('preview34-chart-more')));
  await t.pumpAndSettle();
  final type = find.byKey(const Key('preview34-chart-type-row'));
  await t.ensureVisible(type);
  await t.tap(type);
  await t.pumpAndSettle();
}

Future<void> _openForm(WidgetTester t) async {
  await t.ensureVisible(_tile);
  await t.tap(_tile);
  await t.pumpAndSettle();
}

Future<void> _snapTpo(WidgetTester t, String target) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  });
  File(target).writeAsBytesSync(png!);
}

Widget _arabic(Widget child, {required bool evidence}) => RepaintBoundary(
      key: _root,
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: evidence ? 'TpoArabicEvidence' : null),
        home: child,
      ),
    );

void main() {
  test('pilot dates are exact UTC, never DateTime rollover or drifting minutes',
      () {
    expect(preview34ParseTpoStart('2025-12-01 10:00'), _start);
    expect(preview34ParseTpoStart('2025-02-30 10:00'), isNull);
    expect(preview34ParseTpoStart('2025-12-01 10:01'), isNull);
    expect(preview34ParseTpoStart('2025-12-01 24:00'), isNull);
  });

  testWidgets('moves only between witnessed times on the selected price row',
      (t) async {
    final captures = Platform.environment['TRADELAB_TPO_WITNESS_DIR'];
    if (captures != null) {
      t.view.physicalSize = const Size(390, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.runAsync(() async {
        final fonts = FontLoader('TpoWitness')
          ..addFont(Future.value(ByteData.sublistView(
            File(Platform.environment['EVIDENCE_ROBOTO']!).readAsBytesSync(),
          )));
        await fonts.load();
      });
    }
    final receipt = (await t.runAsync(
      () => _qualified((startUtcMs: _start, rowTicks: 10)),
    ))!;
    await t.pumpWidget(RepaintBoundary(
      key: _root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: captures == null ? null : ThemeData(fontFamily: 'TpoWitness'),
        home: Preview34TpoPilot(receipt: receipt),
      ),
    ));
    await t.pumpAndSettle();
    final earlier = find.byKey(const Key('preview34-tpo-earlier-block'));
    final later = find.byKey(const Key('preview34-tpo-later-block'));
    final witness = find.byKey(const Key('preview34-tpo-witness'));
    expect(t.widget<Text>(witness).data, contains('#1010'));
    expect(t.widget<IconButton>(later).onPressed, isNull);
    if (captures != null) {
      await t.ensureVisible(witness);
      await t.pumpAndSettle();
      await _snapTpo(t, '$captures/tpo-latest-witness.png');
    }
    await t.ensureVisible(earlier);
    await t.tap(earlier);
    await t.pumpAndSettle();
    expect(t.widget<Text>(witness).data, contains('#1005'));
    expect(t.widget<IconButton>(earlier).onPressed, isNull);
    if (captures != null) {
      await t.ensureVisible(witness);
      await t.pumpAndSettle();
      await _snapTpo(t, '$captures/tpo-earlier-witness.png');
    }
    await t.ensureVisible(later);
    await t.tap(later);
    await t.pumpAndSettle();
    expect(t.widget<Text>(witness).data, contains('#1010'));
  });

  testWidgets(
      'qualified ETH-only pilot renders actual A/B witnesses and never replaces the ordinary chart on refusal',
      (t) async {
    final evidence = Platform.environment['TRADELAB_TPO_PILOT_EVIDENCE'];
    final public = Platform.environment['TRADELAB_TPO_OFFICIAL_FIXTURE'];
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    t.view.physicalSize = const Size(390, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
          .readAsBytesSync();
      await (FontLoader('TpoEvidence')
            ..addFont(Future.value(ByteData.sublistView(raw))))
          .load();
    }
    final prepared = (await t.runAsync(() => _qualified(
          (startUtcMs: _start, rowTicks: 10),
          path: public,
        )))!;
    var requests = 0;
    await t.pumpWidget(_app(symbols, (input, current, abort) async {
      expect(input.startUtcMs, _start);
      expect(input.rowTicks, 10);
      if (requests++ != 0)
        throw const FormatException('Simulated source refusal');
      expect(current(), true);
      return prepared;
    }, font: evidence != null ? 'TpoEvidence' : null));
    await t.pumpAndSettle();

    await _picker(t);
    expect(_tile, findsNothing); // default BTC, no verified TPO pilot scope
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();
    await _selectMarket(t, symbols, 'ETHUSDT');
    final original = t.element(_ordinary);

    await _picker(t);
    await _openForm(t);
    final load = find.byKey(const Key('preview34-tpo-load'));
    await t.enterText(
        find.byKey(const Key('preview34-tpo-start')), '2025-02-30 10:00');
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-tpo-invalid')), findsOneWidget);
    expect(requests, 0);
    await t.enterText(
        find.byKey(const Key('preview34-tpo-start')), '2025-12-01 10:00');
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();

    expect(_ordinary, findsNothing);
    expect(find.byKey(const Key('preview34-tpo-rows')), findsOneWidget);
    final coverage = find.byKey(const Key('preview34-tpo-coverage'));
    if (public != null) {
      expect(t.widget<Text>(coverage).data,
          '115 witnessed cells · two 5-minute blocks');
    }
    final selection = find.byKey(const Key('preview34-tpo-selection'));
    final before = t.widget<Text>(selection).data;
    final observedA = find
        .byWidgetPredicate((w) =>
            w.key.toString().startsWith("[<'preview34-tpo-cell-") &&
            w.key.toString().endsWith("-0'>]"))
        .hitTestable();
    if (observedA.evaluate().isNotEmpty) {
      await t.tap(observedA.first);
      await t.pumpAndSettle();
      expect(t.widget<Text>(selection).data, startsWith('Cell A'));
      expect(t.widget<Text>(selection).data, isNot(before));
    } else {
      fail('expected an observed A block mark in the retained visible window');
    }

    if (evidence != null) {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
      final bytes = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data =
              (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return data.buffer
              .asUint8List(data.offsetInBytes, data.lengthInBytes);
        } finally {
          image.dispose();
        }
      });
      File(evidence).writeAsBytesSync(bytes!);
    }

    await t.tap(find.byKey(const Key('preview34-tpo-exit')));
    await t.pumpAndSettle();
    expect(t.element(_ordinary), same(original));
    await _picker(t);
    await _openForm(t);
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();
    expect(
        find.text(
            'ETHUSDT trade coverage could not be verified. TPO was not opened.'),
        findsOneWidget);
    expect(find.byKey(const Key('preview34-tpo-mode')), findsNothing);
    expect(t.element(_ordinary), same(original));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'market change completes existing retirement token and discards late qualified TPO result',
      (t) async {
    final symbols = ValueNotifier<TradeSymbol?>(null);
    addTearDown(symbols.dispose);
    final late = Completer<BinanceTpoRestReceipt>();
    var retired = false, active = true;
    await t.pumpWidget(_app(symbols, (_, current, abort) {
      abort.then((_) {
        retired = true;
        active = current();
      });
      return late.future;
    }));
    await t.pumpAndSettle();
    await _selectMarket(t, symbols, 'ETHUSDT');
    await _picker(t);
    await _openForm(t);
    final load = find.byKey(const Key('preview34-tpo-load'));
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('preview34-trade-snapshot-pending')),
        findsOneWidget);
    await _selectMarket(t, symbols, 'BTCUSDT');
    expect(retired, true);
    expect(active, false);
    late.complete((await t
        .runAsync(() => _qualified((startUtcMs: _start, rowTicks: 10))))!);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-tpo-mode')), findsNothing);
    expect(_ordinary, findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      '320dp Arabic UTC picker selects date and minute slot, reviews midnight, and cannot step past closed cutoff',
      (t) async {
    final evidence = Platform.environment['TRADELAB_TPO_ARABIC_FORM'];
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
          .readAsBytesSync();
      await (FontLoader('TpoArabicEvidence')
            ..addFont(Future.value(ByteData.sublistView(raw))))
          .load();
    }
    Preview34TpoRequest? chosen;
    await t.pumpWidget(_arabic(
        Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      key: const Key('open-form'),
                      onPressed: () async {
                        chosen = await showPreviewPanel<Preview34TpoRequest>(
                            context,
                            'اختيار فترة TPO',
                            Preview34TpoRequestPanel(
                                clock: () => DateTime.utc(2025, 12, 3, 0, 7)),
                            compact: true,
                            fitContent: true);
                      },
                      child: const Text('فتح اختيار الوقت'),
                    ))),
        evidence: evidence != null));
    await t.tap(find.byKey(const Key('open-form')));
    await t.pumpAndSettle();
    final calendar = find.byKey(const Key('preview34-tpo-calendar'));
    await t.ensureVisible(calendar);
    await t.tap(calendar);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('preview34-calendar-day-2025-12-2')));
    await t.pumpAndSettle();

    final time = find.byKey(const Key('preview34-tpo-choose-time'));
    await t.ensureVisible(time);
    await t.tap(time);
    await t.pumpAndSettle();
    final hour = find.byKey(const Key('preview34-tpo-hour-23'));
    final minute = find.byKey(const Key('preview34-tpo-minute-55'));
    final use = find.byKey(const Key('preview34-tpo-time-use'));
    for (final item in [hour, minute, use]) {
      await t.ensureVisible(item);
      await t.tap(item);
      await t.pumpAndSettle();
    }

    final first = find.byKey(const Key('preview34-tpo-window-a'));
    final second = find.byKey(const Key('preview34-tpo-window-b'));
    final close = find.byKey(const Key('preview34-tpo-window-end'));
    expect(t.widget<Text>(first).data, '2025-12-02 23:55');
    expect(t.widget<Text>(second).data, '2025-12-03 00:00');
    expect(t.widget<Text>(close).data, '2025-12-03 00:05');
    expect(t.widget<Text>(close).textDirection, TextDirection.ltr);
    final next = find.byKey(const Key('preview34-tpo-next-window'));
    final previous = find.byKey(const Key('preview34-tpo-previous-window'));
    expect(t.widget<PreviewAction>(next).onPressed, isNull);
    await t.ensureVisible(previous);
    await t.tap(previous);
    await t.pumpAndSettle();
    expect(t.widget<Text>(first).data, '2025-12-02 23:45');
    await t.tap(next);
    await t.pumpAndSettle();
    expect(t.widget<PreviewAction>(next).onPressed, isNull);
    if (evidence != null) await _snapTpo(t, evidence);

    final row = find.byKey(const Key('preview34-tpo-row-ticks'));
    await t.ensureVisible(row);
    await t.enterText(row, '٢٥');
    final load = find.byKey(const Key('preview34-tpo-load'));
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();
    expect(chosen, (
      startUtcMs: DateTime.utc(2025, 12, 2, 23, 55).millisecondsSinceEpoch,
      rowTicks: 25
    ));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      '320dp Arabic admitted profile keeps A before B and selects exact distinct market witnesses',
      (t) async {
    final evidence = Platform.environment['TRADELAB_TPO_ARABIC_CHART'];
    final beforeImage = Platform.environment['TRADELAB_TPO_ARABIC_BEFORE'];
    final public = Platform.environment['TRADELAB_TPO_OFFICIAL_FIXTURE'];
    t.view.physicalSize = const Size(320, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    if (evidence != null) {
      final raw = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
          .readAsBytesSync();
      // One family per test bundle to avoid font-loader duplicate registration.
      await (FontLoader('TpoArabicChartEvidence')
            ..addFont(Future.value(ByteData.sublistView(raw))))
          .load();
    }
    final receipt = (await t.runAsync(
        () => _qualified((startUtcMs: _start, rowTicks: 10), path: public)))!;
    await t.pumpWidget(RepaintBoundary(
        key: _root,
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily: evidence != null ? 'TpoArabicChartEvidence' : null),
          home: Preview34TpoPilot(receipt: receipt),
        )));
    await t.pumpAndSettle();
    expect(find.text('فرصة السعر الزمني'), findsOneWidget);
    final a = find.byKey(const Key('preview34-tpo-heading-0'));
    final b = find.byKey(const Key('preview34-tpo-heading-1'));
    expect(Directionality.of(t.element(a)), TextDirection.ltr);
    expect(t.getCenter(a).dx, lessThan(t.getCenter(b).dx));
    final marks = receipt.profile.stamps;
    final common = marks.firstWhere((x) =>
        x.block == 0 && marks.any((y) => y.block == 1 && y.row == x.row));
    final right = marks.firstWhere((x) => x.block == 1 && x.row == common.row);
    final list = find.descendant(
        of: find.byKey(const Key('preview34-tpo-rows')),
        matching: find.byType(Scrollable));
    final position = t.state<ScrollableState>(list).position;
    position.jumpTo(((receipt.profile.lastRow - common.row) * 40.0)
        .clamp(0.0, position.maxScrollExtent));
    await t.pumpAndSettle();
    for (final mark in [common, right]) {
      final cell =
          find.byKey(Key('preview34-tpo-cell-${mark.row}-${mark.block}'));
      await t.ensureVisible(cell);
      await t.tap(cell);
      await t.pumpAndSettle();
      final witness = receipt.profile.witness(mark);
      final rendered = find.byKey(const Key('preview34-tpo-witness'));
      expect(
          t.widget<Text>(rendered).data, contains('#${witness.aggregateId}'));
      final block = find.byKey(const Key('preview34-tpo-selected-block-time'));
      expect(t.widget<Text>(block).data,
          mark.block == 0 ? '10:00–10:05 UTC' : '10:05–10:10 UTC');
      final time = find.byKey(const Key('preview34-tpo-witness-time'));
      expect(
          t.widget<Text>(time).data,
          DateTime.fromMillisecondsSinceEpoch(witness.utcMs, isUtc: true)
              .toIso8601String());
    }
    final retiredTap = t.widget<InkWell>(
      find.byKey(Key('preview34-tpo-cell-${common.row}-${common.block}')),
    ).onTap!;
    final witnessKey = find.byKey(const Key('preview34-tpo-witness'));
    final witnessTime = find.byKey(const Key('preview34-tpo-witness-time'));
    final sourceBefore = t.widget<Text>(witnessKey).data;
    final timeBefore = t.widget<Text>(witnessTime).data;
    final rowEntry = find.byKey(const Key('preview34-tpo-regroup-ticks'));
    final regroup = find.byKey(const Key('preview34-tpo-regroup-apply'));
    Future<void> apply(String value) async {
      await t.ensureVisible(rowEntry);
      await t.enterText(rowEntry, value);
      await t.tap(regroup);
      await t.pumpAndSettle();
    }

    final coverage = find.byKey(const Key('preview34-tpo-coverage'));
    final coverageBefore = t.widget<Text>(coverage).data;
    if (beforeImage != null) await _snapTpo(t, beforeImage);
    await apply('0');
    expect(
        find.byKey(const Key('preview34-tpo-regroup-invalid')), findsOneWidget);
    expect(t.widget<Text>(coverage).data, coverageBefore);
    expect(t.widget<Text>(witnessKey).data, sourceBefore);
    if (public != null) {
      await apply('1');
      expect(find.byKey(const Key('preview34-tpo-regroup-invalid')),
          findsOneWidget);
      expect(t.widget<Text>(coverage).data, coverageBefore);
      expect(t.widget<Text>(witnessKey).data, sourceBefore);
    }
    await apply('١٠٠٠٠٠');
    expect(
        find.byKey(const Key('preview34-tpo-regroup-invalid')), findsNothing);
    expect(t.widget<Text>(witnessKey).data, sourceBefore);
    expect(t.widget<Text>(witnessTime).data, timeBefore);
    expect(t.widget<Text>(coverage).data, startsWith('2 '));
    retiredTap();
    await t.pumpAndSettle();
    expect(t.widget<Text>(witnessKey).data, sourceBefore);
    expect(t.widget<Text>(witnessTime).data, timeBefore);
    expect(t.takeException(), isNull);
    final pinned = receipt.profile.witness(right);
    final divisor = 100000 * receipt.profile.tickUnits;
    final firstInBand = receipt.window.source.firstWhere((print) =>
        print.utcMs >= _start + 300000 &&
        print.utcMs < _start + 600000 &&
        print.priceUnits ~/ divisor == pinned.priceUnits ~/ divisor);
    final fineCause = find.byKey(const Key('preview34-tpo-first-witness'));
    if (firstInBand.aggregateId != pinned.aggregateId) {
      expect(t.widget<Text>(fineCause).data,
          contains('#${firstInBand.aggregateId}'));
    } else {
      expect(fineCause, findsNothing);
    }
    if (evidence != null) await _snapTpo(t, evidence);
    await apply('10');
    expect(t.widget<Text>(coverage).data, coverageBefore);
    expect(t.widget<Text>(witnessKey).data, sourceBefore);
    final timeControl = find.byKey(const Key('preview34-tpo-focus-poc'));
    final poc = receipt.profile.pointOfControl;
    await t.ensureVisible(timeControl);
    await t.tap(timeControl);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('preview34-tpo-poc-row')).hitTestable(),
        findsOneWidget);
    expect(t.widget<Text>(witnessKey).data,
        contains('#${receipt.profile.witness(poc.firstCell).aggregateId}'));
    expect(t.widget<Text>(find.byKey(const Key('preview34-tpo-poc'))).data,
        contains('${poc.count}'));
    final areaBounds = find.byKey(const Key('preview34-tpo-value-area-bounds'));
    final areaCoverage =
        find.byKey(const Key('preview34-tpo-value-area-coverage'));
    final va = receipt.profile.defaultValueArea;
    expect(t.widget<Text>(areaCoverage).data,
        contains('${va.occupied}/${va.total}'));
    if (public != null) {
      // Independent Decimal/CSV tally from the checksum-matched Binance Vision
      // 2025-12-01 ETHUSDT archive (SHA-256 9b5f02f3376339a5bb4a2f0038b5cb31e42973740c8bebb70083fa74ef11b9ca).
      // There are 44 equally occupied bands; 28430 is at the exact midpoint.
      expect((poc.firstCell.row, poc.firstCell.block, poc.count),
          (28430, 0, 2));
      expect(receipt.profile.witness(poc.firstCell).aggregateId, 1818734711);
      expect(t.widget<Text>(witnessKey).data, contains('#1818734711'));
      expect(t.widget<Text>(witnessTime).data, '2025-12-01T10:01:06.956Z');
      expect((va.lowRow, va.highRow, va.occupied, va.total),
          (28415, 28455, 82, 115));
      expect(t.widget<Text>(areaCoverage).data, contains('82/115'));
      expect(t.widget<Text>(areaBounds).data, 'VAL 2841.5 · VAH 2845.59');
    }
    final evidenceVa = Platform.environment['TRADELAB_TPO_VALUE_AREA_EVIDENCE'];
    if (evidenceVa != null && public != null) {
      await _snapTpo(t, evidenceVa);
    }
    Future<void> tapArea(String id) async {
      final target = find.byKey(Key('preview34-tpo-$id'));
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }
    await tapArea('edit-value-area');
    final entry = find.byKey(const Key('preview34-tpo-value-area-percent'));
    final pocWitnessText = t.widget<Text>(witnessKey).data;
    await t.enterText(entry, '١٠١');
    await tapArea('value-area-apply');
    expect(find.byKey(const Key('preview34-tpo-value-area-invalid')),
        findsOneWidget);
    expect(t.widget<Text>(areaCoverage).data, contains('${va.occupied}/${va.total}'));
    await t.enterText(entry, '١٠٠');
    await tapArea('value-area-apply');
    expect(find.byKey(const Key('preview34-tpo-value-area-invalid')), findsNothing);
    expect(t.widget<Text>(areaCoverage).data, contains('${va.total}/${va.total}'));
    expect(t.widget<Text>(witnessKey).data, pocWitnessText);
    for (final (name, row) in [
      ('VAL', receipt.profile.firstRow),
      ('VAH', receipt.profile.lastRow),
    ]) {
      final observed = marks.where((mark) => mark.row == row).reduce(
          (a, b) => a.block < b.block ? a : b);
      await tapArea('focus-$name');
      final exact = receipt.profile.witness(observed);
      if (public != null) {
        // Independent decimal grouping of the public window: each occupied
        // cell uses its first actual print, not the price-band midpoint.
        expect((row, exact.aggregateId, exact.utcMs), name == 'VAL'
            ? (28395, 1818733760, 1764583200110)
            : (28465, 1818737239, 1764583567337));
      }
      expect(t.widget<Text>(witnessKey).data, contains('#${exact.aggregateId}'));
      expect(t.widget<Text>(witnessTime).data, DateTime.fromMillisecondsSinceEpoch(
          exact.utcMs, isUtc: true).toIso8601String());
      if (evidenceVa != null && public != null) {
        await t.ensureVisible(witnessTime);
        await t.pumpAndSettle();
        await _snapTpo(t, evidenceVa.replaceFirst(RegExp(r'\.png$'), '-100pct-$name.png'));
      }
    }
    final highWitness = t.widget<Text>(witnessKey).data;
    await apply('١٠٠٠٠٠');
    expect(t.widget<Text>(areaCoverage).data, contains('100'));
    expect(t.widget<Text>(witnessKey).data, highWitness);
    expect(t.takeException(), isNull);
  });
}
