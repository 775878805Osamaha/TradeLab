import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_strategy_results.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_ui.dart';
import 'package:tradelab_flutter/pine_runtime/pine_chart_adapter.dart';
import 'package:tradelab_flutter/pine_runtime/pine_models.dart';
import 'package:tradelab_flutter/pine_runtime/pine_runtime_service.dart';
import 'package:tradelab_flutter/pine_runtime/pine_strategy_report.dart';
import 'package:tradelab_flutter/pine_runtime/pine_workspace.dart';

const _root = Key('strategy-fees-witness');
Finder _key(String label) => find.byKey(ValueKey(label));

PineStrategyReport _receipt(List<({String? side, String fee})> fills,
    List<({String? entry, String? exit})> closes) {
  return PineStrategyReport.fromResult(
    PineResult.fromWire({
      'version': 1,
      'ok': true,
      'output_sha256': '0' * 64,
      'source_sha256': '1' * 64,
      'timing': <String, Object?>{},
      'cursor': {'mode': 'historical'},
      'events': [
        {
          'strategy': {
            'time_close': 60000,
            'post_fill': {
              'equity': '100',
              'netprofit': '0',
              'openprofit': '0',
              'closed_count': closes.length,
              'fills': [
                for (final row in fills)
                  {
                    'fee': row.fee,
                    'side': row.side,
                    'price': '100',
                    'quantity': '1',
                  }
              ],
              'new_closed': [
                for (final row in closes)
                  {
                    'entry_fee': row.entry,
                    'exit_fee': row.exit,
                    'quantity': '1',
                    'entry_price': '100',
                    'exit_price': '101',
                    'net_profit': '0',
                  }
              ],
            },
          },
        },
      ],
    }, expectedMode: PineMode.historical),
  )!;
}

void main() {
  final env = Platform.environment;
  final folder = env['TRADELAB_STRATEGY_COST_RENDER'];
  final native = [
    'TRADELAB_PINE_BRIDGE',
    'TRADELAB_PY_HOME',
    'TRADELAB_PINE_MODULES'
  ].every(env.containsKey);
  if (folder != null) {
    setUpAll(() async {
      for (final (font, filename) in [
        ('CostLatin', 'NotoSans-Regular.ttf'),
        ('CostArabic', 'NotoSansArabic-Regular.ttf'),
      ]) {
        final bytes =
            File('/usr/share/fonts/truetype/noto/$filename').readAsBytesSync();
        await (FontLoader(font)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    });
  }

  test('fees retain exact decimals without re-adding realized allocations', () {
    final audit = _receipt([
      (side: 'buy', fee: '0.1'),
      (side: 'sell', fee: '0.2'),
      (side: 'buy', fee: '1e-14'),
      (side: 'sell', fee: '0'),
    ], [
      (entry: '0.05', exit: '0.20'),
    ]).executionCostAudit!;
    expect(audit.all, (count: 4, feeBearing: 3, fees: '0.30000000000001'));
    expect(audit.buys, (count: 2, feeBearing: 2, fees: '0.10000000000001'));
    expect(audit.sells, (count: 2, feeBearing: 1, fees: '0.2'));
    expect(audit.closedAllocation,
        (count: 1, entryFees: '0.05', exitFees: '0.2', combinedFees: '0.25'));
    final empty = _receipt([], []).executionCostAudit!;
    expect(empty.all, (count: 0, feeBearing: 0, fees: '0'));
    expect(empty.closedAllocation!.combinedFees, '0');
  });

  test('unavailable grouping or allocations cannot disguise missing evidence',
      () {
    final audit =
        _receipt([(side: null, fee: '0.5')], [(entry: '0.4', exit: null)])
            .executionCostAudit!;
    expect(audit.all.fees, '0.5');
    expect(audit.buys, isNull);
    expect(audit.sells, isNull);
    expect(audit.closedAllocation, isNull);
    expect(
        _receipt([(side: 'buy', fee: '-0.1')], []).executionCostAudit, isNull);
  });

  test('close exposure counts signed samples without implying gap duration', () {
    PineStrategyReport receipt(List<String?> sizes) =>
        PineStrategyReport.fromResult(PineResult.fromWire({
          'version': 1, 'ok': true, 'output_sha256': '0' * 64,
          'source_sha256': '1' * 64, 'timing': <String, Object?>{},
          'cursor': {'mode': 'historical'},
          'events': [
            for (final (i, size) in sizes.indexed)
              {'strategy': {
                'time_close': i == 0 ? 60000 : 60000 * (i + 10),
                'post_fill': {
                  'equity': '100', 'netprofit': '0', 'openprofit': '0',
                  if (size != null)
                    'position': size == 'flat' ? null : {'quantity_signed': size},
                  'closed_count': 0, 'new_closed': [], 'fills': [],
                },
              }},
          ],
        }, expectedMode: PineMode.historical))!;
    expect(receipt(['1e-380', '-2', 'flat', 'flat']).closeExposure,
        (longCloses: 1, shortCloses: 1, flatCloses: 2));
    expect(receipt(['flat', 'flat']).closeExposure,
        (longCloses: 0, shortCloses: 0, flatCloses: 2));
    for (final bad in [null, '-0', 'NaN', 'Infinity', '1e999']) {
      expect(receipt(['1', bad, 'flat']).closeExposure, isNull);
    }
  });

  for (final locale in ['ar', 'en']) {
    testWidgets(
        '$locale compact Strategy Tester uses actual native fee receipts and rewinds',
        (t) async {
      t.view.physicalSize = const Size(240, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final service = (await t.runAsync(() => PineRuntimeService.start(
            directJsonWire: true,
            bridgePath: env['TRADELAB_PINE_BRIDGE']!,
            pythonHome: env['TRADELAB_PY_HOME']!,
            modulesPath: env['TRADELAB_PINE_MODULES']!,
          )))!;
      final manager = PineWorkspaceManager(service);
      addTearDown(service.close);
      addTearDown(manager.close);
      final script = PineWorkspaceScript(
          id: 'fee-witness',
          title: 'Commission witness',
          kind: PineLaneKind.strategy,
          source: '''//@version=6
strategy("Commission witness", process_orders_on_close=true, commission_type=strategy.commission.percent, commission_value=1)
if bar_index==0
    strategy.entry("L",strategy.long,qty=1)
if bar_index==1
    strategy.close("L")
if bar_index==2
    strategy.entry("S",strategy.short,qty=1)
if bar_index==3
    strategy.close("S")
if bar_index==4
    strategy.entry("R",strategy.long,qty=2)
''');
      const observed = [100.0, 112.0, 105.0, 108.0, 110.0];
      final candles = [
        for (var i = 0; i < observed.length; i++)
          PineChartCandle(
              TradeCandle(
                  observed[i], observed[i] + 1, observed[i] - 1, observed[i],
                  sourceVolume: 100),
              1700000000000 + i * 60000,
              1700000000000 + (i + 1) * 60000),
      ];
      Future<List<PineWorkspaceLane>> run({int? prefix}) async =>
          (await t.runAsync(() => manager.evaluate(
                workspace: PineWorkspaceSnapshot([script]),
                symbol: 'TEST:PAIR',
                timeframe: '1',
                candles: candles,
                mode: prefix == null ? PineMode.historical : PineMode.replay,
                cursorExclusive: prefix,
              )))!;
      Future<void> show(List<PineWorkspaceLane> lanes) async {
        expect(lanes.single.error, isNull);
        await t.pumpWidget(RepaintBoundary(
            key: _root,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(locale),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: preview34Theme(
                  locale == 'ar' ? Brightness.dark : Brightness.light,
                  fontFamily: folder == null
                      ? null
                      : locale == 'ar'
                          ? 'CostArabic'
                          : 'CostLatin',
                  fontFamilyFallback: folder == null
                      ? null
                      : const ['CostLatin', 'CostArabic']),
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.25)),
                  child: child!),
              home: Scaffold(body: Preview34StrategyResults(lanes: lanes)),
            )));
        await t.pumpAndSettle();
      }

      Future<void> tap(String id) async {
        final target = _key(id);
        if (target.hitTestable().evaluate().isEmpty) {
          // On narrow layouts a scrolled metric can leave the group controls
          // just outside the viewport. Scroll them back like a phone user.
          final scroll = find.descendant(
              of: _key('strategy-fees-scroll'),
              matching: find.byType(Scrollable));
          await t.scrollUntilVisible(target, -95, scrollable: scroll);
          await t.pumpAndSettle();
        }
        expect(target.hitTestable(), findsOneWidget, reason: id);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      Future<void> metric(String key, String value) async {
        final target = _key(key);
        if (target.hitTestable().evaluate().isEmpty) {
          final scroll = find.descendant(
              of: _key('strategy-fees-scroll'),
              matching: find.byType(Scrollable));
          await t.scrollUntilVisible(target, 95, scrollable: scroll);
          await t.pumpAndSettle();
        }
        expect(find.descendant(of: target, matching: find.text(value)),
            findsOneWidget);
      }

      Future<void> exposure(String expected) async {
        final control = _key('strategy-close-exposure');
        final scroll = find.descendant(
            of: _key('strategy-overview-scroll'), matching: find.byType(Scrollable));
        await t.scrollUntilVisible(control, 190, scrollable: scroll);
        await t.pumpAndSettle();
        expect(control.hitTestable(), findsOneWidget);
        await t.tap(control);
        await t.pumpAndSettle();
        expect(find.descendant(
          of: _key('strategy-close-exposure-coverage'),
          matching: find.text(expected),
        ), findsOneWidget);
        if (folder != null) {
          await t.runAsync(() async {
            final boundary =
                t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
            final image = await boundary.toImage();
            try {
              final out = (await image.toByteData(format: ui.ImageByteFormat.png))!;
              File('$folder/TradeLab-Strategy-CloseExposure-$locale-Linux.png')
                  .writeAsBytesSync(out.buffer.asUint8List(
                      out.offsetInBytes, out.lengthInBytes));
            } finally {
              image.dispose();
            }
          });
        }
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }

      await show(await run());
      await exposure('3 / 5');
      await tap('strategy-view-2');
      await tap('strategy-ledger-kind-2');
      await metric('strategy-fees-paid', '6.45');
      await metric('strategy-fees-fills', '5');
      await tap('strategy-fees-group-1');
      await metric('strategy-fees-paid', '4.28');
      await tap('strategy-fees-group-2');
      await metric('strategy-fees-paid', '2.17');
      await metric('strategy-fees-entry', '2.05');
      await metric('strategy-fees-exit', '2.2');
      await metric('strategy-fees-combined', '4.25');

      if (folder != null) {
        t.view.physicalSize = const Size(320, 920);
        await t.pumpAndSettle();
        final area = find.descendant(
            of: _key('strategy-fees-scroll'),
            matching: find.byType(Scrollable));
        t.state<ScrollableState>(area).position.jumpTo(0);
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final boundary =
              t.renderObject<RenderRepaintBoundary>(find.byKey(_root));
          final image = await boundary.toImage();
          try {
            final out =
                (await image.toByteData(format: ui.ImageByteFormat.png))!;
            File('$folder/TradeLab-Strategy-Fees-$locale-Linux.png')
                .writeAsBytesSync(out.buffer
                    .asUint8List(out.offsetInBytes, out.lengthInBytes));
          } finally {
            image.dispose();
          }
        });
      }

      await show(await run(prefix: 3));
      // The new causal report reinitializes its ledger view; reopen Fees.
      await tap('strategy-ledger-kind-2');
      await metric('strategy-fees-paid', '3.17');
      expect(find.text('6.45'), findsNothing);
      await metric('strategy-fees-combined', '2.12');
      await tap('strategy-view-0');
      await exposure('2 / 3');
      expect(t.takeException(), isNull);
    }, skip: !native);
  }
}
