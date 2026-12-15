import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tradelab_flutter/data/binance_trade_tpo_rest.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_chart_screen.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_tpo_pilot.dart';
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

void main() {
  test('pilot dates are exact UTC, never DateTime rollover or drifting minutes',
      () {
    expect(preview34ParseTpoStart('2025-12-01 10:00'), _start);
    expect(preview34ParseTpoStart('2025-02-30 10:00'), isNull);
    expect(preview34ParseTpoStart('2025-12-01 10:01'), isNull);
    expect(preview34ParseTpoStart('2025-12-01 24:00'), isNull);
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
}
